# URL 自动标题

> 文档类型：设计 / 实施方案
> 状态：已实现（2026-11-28）
> 上游：[核心链接模型](links-model.md)
> 相关：[浏览器插件](extension-collector.md)、
> [URL 规范化](../lib/slink/links/url_normalizer.ex)

## 1. 目标与范围

让用户"只给 URL"也能创建链接：服务端从 URL 推导一个可用标题，替代当前
`title` 必填的限制。只处理简单、可预测的情况；URL 没有可用 path 时，回退到
host，再回退到原始 URL。

范围：

- 服务端新增标题推导模块，并接入 Ash `:create`
- `collect_from_url` 允许省略 `title`
- 单元测试 + 集成测试

不包含：抓取网页 `<title>`、站点名识别、IDN/punycode 转换、批量回填历史数据。

## 2. 已确认决策

| 项 | 决策 |
|---|---|
| 大小写 | 首字母大写，其余字符保持原样（只 upcase 第一个字素，不 downcase 后续） |
| 扩展名 | 去掉常用扩展名：`.html`、`.htm`、`.php`、`.asp`、`.aspx`、`.jsp`（不含 `.pdf`，PDF 文件名通常本身就有意义） |
| path 范围 | 拼接全部 path 段（空格连接），不含 host；不做数字段特例、不做单复数转换 |
| 回退 | 没有可用 path（空、只剩 `index`/`default`/`home`、去扩展名后为空）→ host；host 也不可用 → 原始 URL |

## 3. 模块与 API

新增 `Slink.Links.UrlTitle`（[lib/slink/links/url_title.ex](../lib/slink/links/url_title.ex)）：

```elixir
@spec derive(String.t()) :: String.t()
def derive(url)
```

约定：

- **永不返回 `nil` 或空串**，结果截断到 300 字符（与 `links.title` 的
  `max_length: 300` 一致）
- 纯函数，不发网络请求
- 内部复用 `Slink.Links.UrlNormalizer.normalize/1`，从而复用同一套 host
  规范化（小写、去 `www.`、默认端口、IPv6 方括号），不重复实现

```elixir
def derive(url) do
  case UrlNormalizer.normalize(url) do
    {:ok, %{url: stored_url, host: host}} ->
      path_title(stored_url) || host

    {:error, _reason} ->
      url
  end
  |> String.trim()
  |> truncate()
end
```

`stored_url` 是规范化后的存储 URL（已去末尾 `/`），`host` 已按站点语义处理。

## 4. 标题生成规则

按顺序执行：

1. `UrlNormalizer.normalize/1` 失败（非 http(s)、无法解析、空串）→ 原始 URL
2. 取 path（`nil` / `/` 视为空），按 `/` 切成 segment，丢弃空段
3. 对每个 segment 百分号解码（`URI.decode/1`，兼容中文与其他 UTF-8）
4. 每个 segment 若以常用扩展名结尾，去掉扩展名
5. 每个 segment 把 `-`、`_`、`+` 连续串替换为空格，压缩空白并 trim；丢弃变空的段
6. 若最后一段是 `index` / `default` / `home`（大小写不敏感），丢弃该段
   （例如 `/docs/index.html` → `Docs`）
7. 若已无 segment → host；host 也空 → 原始 URL
8. 剩下的 segment 用单个空格连接
9. 首字母大写（只处理第一个字素，`iPhone` → `IPhone`，`2026-launch` 不变）
10. 截断到 300 字符

### 示例

| 输入 URL | 生成标题 |
|---|---|
| `https://example.com/` | `example.com` |
| `https://www.example.com/` | `example.com` |
| `https://example.com/blog/getting-started` | `Blog getting started` |
| `https://example.com/path/to/page.html` | `Path to page` |
| `https://example.com/%E6%96%87%E7%AB%A0/` | `文章` |
| `https://example.com/news/2026/11/launch?utm_source=x#top` | `News 2026 11 launch` |
| `https://example.com/articles/1/` | `Articles 1` |
| `https://example.com/year/2026` | `Year 2026` |
| `https://example.com/2026/11` | `2026 11` |
| `https://example.com/12345` | `12345` |
| `https://example.com/a/3f2a9c1b8d` | `A 3f2a9c1b8d` |
| `https://example.com/docs/index.html` | `Docs` |
| `https://example.com/files/report.pdf` | `Files report.pdf` |
| `https://example.com:8443/app` | `App` |
| `https://user:pass@example.com/path/to/page.html` | `Path to page` |
| `ftp://example.com/a` | `ftp://example.com/a` |
| `not a url` | `not a url` |

> 注：
>
> - 标题只由 path 组成，不含 host；path 为空时才回退 host。
> - 所有段拼接，不做"哪一段更重要"的判断，也不用数字段特例：`/articles/1/`
>   自然得到 `Articles 1`。
> - 不做英文单复数转换（`articles` 保持 `Articles` 而非 `Article`）。复数规则
>   （`-ies`/`-es`/不规则变化）容易出错并误伤 `news`、`series` 等，为保持简单
>   可预测先不做。
> - 十六进制串、UUID 等段原样保留，不做"是否像 ID"的猜测。
> - 路径较深时标题会更长（如文档站），由 300 字符截断兜底。

## 5. 接入 Ash

新增 `Slink.Links.Changes.DeriveTitle`
（[lib/slink/links/changes/derive_title.ex](../lib/slink/links/changes/derive_title.ex)）：

```elixir
def change(changeset, _opts, _context) do
  if blank?(Ash.Changeset.get_attribute(changeset, :title)) do
    url = Ash.Changeset.get_attribute(changeset, :url)
    Ash.Changeset.force_change_attribute(changeset, :title, UrlTitle.derive(url))
  else
    changeset
  end
end
```

`blank?` 同时覆盖 `nil` 与纯空白字符串。

在 `Link` 的 `:submit` action 中，紧跟 `PrepareUrl` 之后插入：

```elixir
change Slink.Links.Changes.PrepareUrl
change Slink.Links.Changes.DeriveTitle
```

这样一条 change 链就同时覆盖：

- 收藏 URL（`Slink.Links.collect/3` → Link 的 `:submit`）
- JSON API `POST /links`（`:create`）
- AshAdmin 创建

收藏入口的 `title` 参数为可选（保留 `max_length: 300`）。`links.title` 属性
保持 `allow_nil? false`，由 change 在校验前填充。

> 收藏时传入的标题会写入收藏者可空的 `user_links.title` 作为私人覆盖；
> 未传则保持 NULL，展示时回退到共享的 `links.title`。详见
> [收藏功能设计](collect-design.md)第 7 节。

风险与兜底：已用集成测试确认 Ash 的自定义 change 在 `allow_nil?: false` 的
`title` 校验前执行，change 方案成立，无需改用入口预填。

另外，`collect_from_url` 的 `title` 参数放宽后，`run` 里改为
`Ash.ActionInput.get_argument(input, :title)` 读取——省略参数时
`input.arguments` 里没有 `:title` 键，直接访问 `input.arguments.title` 会抛
`KeyError`。

## 6. 插件侧（可选，另行确认）

当前 [extension/src/shared/url.ts](../extension/src/shared/url.ts) 的
`pageTitle/2` 在 `tab.title` 为空时自行填 hostname，服务端因此收不到空值，
不会用 path 生成更好的标题。

建议后续将其简化为：trim + 截断，空则提交 `""`，把回退完全交给服务端。
本方案不强制包含此改动。

## 7. 测试计划

### 单元测试 `test/slink/links/url_title_test.exs`

覆盖第 4 节示例表，外加：

- 超过 300 字符的标题被截断且结果长度 ≤ 300
- 全空白 URL、非法 URL 不崩溃
- 用户输入 `iPhone-review` → `IPhone review`（只首字母大写）
- `/articles/1/` → `Articles 1`；`/2026/11` → `2026 11`
- `/path/to/page.html` → `Path to page`；`/docs/index.html` → `Docs`
- 十六进制 / UUID 段原样保留为标题的一部分
- 带非默认端口的 host 回退保留端口

### 集成测试（`test/slink/links/link_test.exs`）

- `:create` 只传 `url`，创建成功且 `title` 为推导值
- `:create` 传空白 `title`，同样被推导
- `:create` 传正常 `title`，原样保留（不被覆盖）
- `collect_from_url` 省略 `title` 参数，返回的 `"title"` 为推导值
- 推导标题长度不超过 300

断言使用 `Ash`/`Phoenix.LiveViewTest` 的高层 API 与关键字段，不测实现细节。

## 8. 验收标准

- `mix precommit` 通过，全部测试通过
- 只给 URL 能通过 `collect_from_url` 与 JSON API `:create` 成功创建链接
- 正常标题不被改写
- 无法推导时有确定的回退（host → URL），绝不产生空标题

## 9. 改动清单

| 文件 | 类型 | 说明 |
|---|---|---|
| `lib/slink/links/url_title.ex` | 新增 | 标题推导模块 |
| `lib/slink/links/changes/derive_title.ex` | 新增 | Ash change |
| `lib/slink/links/link.ex` | 修改 | `:create` 挂 change；`collect_from_url` 的 `title` 参数放宽 |
| `test/slink/links/url_title_test.exs` | 新增 | 单元测试 |
| `test/slink/links/link_test.exs` | 修改 | 集成测试 |
| `docs/README.md` | 修改 | 索引增加本文档 |

## 10. 实现记录

按第 9 节完成，`mix precommit` 通过（100 个测试）。

- 单元测试：[url_title_test.exs](../test/slink/links/url_title_test.exs)（12 个）
- 集成测试：[link_test.exs](../test/slink/links/link_test.exs)（新增 4 个，
  覆盖 `:create` 无标题 / 空白标题 / 保留自定义标题，以及 `collect_from_url`
  省略 `title`）

后续可选项：第 6 节的插件侧对齐尚未执行。
