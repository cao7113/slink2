# Slink Collector

把当前网页收藏到 Slink2 的浏览器扩展。技术栈与 eim 插件一致：WXT + Svelte 5 +
TypeScript + Bun。

完整技术方案见 [`../docs/extension-slink-collector.md`](../docs/extension-slink-collector.md)。

## 开发

```sh
bun install
bun run dev        # 开发模式
bun run check      # svelte-check
```

unpacked 构建（开发 / 本地生产，带固定扩展 ID）：

```sh
WXT_UNPACKED=1 bun run build
```

然后在 `chrome://extensions` 开启开发者模式，选择“加载已解压的扩展程序”，
指向 `.output/chrome-mv3`。

普通的 `bun run build` / `bun run zip` 视为商店构建，**不会**写入
`manifest.key`。

## 固定扩展 ID

`wxt.config.ts` 中的公钥决定 unpacked 扩展 ID：

```text
oighpghbpdkkfkilbhkmiladpiohklae
```

回调地址：

```text
https://oighpghbpdkkfkilbhkmiladpiohklae.chromiumapp.org/
```

Authx 本地开发客户端为 `00000000-0000-7000-8000-000000000006`，已在
`_local/authx/config/dev.exs` 登记。改动公钥会导致扩展 ID 变化，必须同步
更新 Authx 的 redirect_uri。

## 环境

见 `src/shared/environments.ts`：

| 环境 | API | Authx |
|---|---|---|
| 本地开发 | `http://localhost:4004` | `http://localhost:4000` |
| 本地生产 | `https://slink2.s` | `https://authx.s` |

`https://slink2.s` 使用本地证书，需要在系统中信任本地 CA。

## 检查

```sh
bun run check
WXT_UNPACKED=1 bun run build
```

> 注意：Svelte 组件即使是静态占位，也建议保留 `<script lang="ts">`，
> 否则 svelte-check 可能对 `.svelte` 导入报类型声明缺失。
