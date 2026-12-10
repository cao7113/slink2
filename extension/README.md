# Slink Collector

把当前网页收藏到 Slink2 的浏览器扩展。技术栈与 eim 插件一致：WXT + Svelte 5 +
TypeScript + Bun。

完整技术方案见 [`../docs/extension.md`](../docs/extension.md)。

## 开发

```sh
bun install
bun run dev        # 开发模式
bun run check      # svelte-check
```

开发模式启动时默认打开当前环境（开发 → `http://localhost:4004`，生产 →
`https://slink2.s`）的首页。可通过 `WXT_START_URL` 指定初始页面：

```sh
WXT_START_URL=http://localhost:4004/links bun run dev
```

`wxt` 的 `--mode`（或 `-m`）决定构建环境：`build` / `zip` 默认
`production`，其余（含 `dev`）默认 `development`。`WXT_UNPACKED=1` 仍可在
production 构建中写入固定扩展 ID。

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

Authx 扩展 client 由 Slink2 服务端在首次需要时按 client name 注册（见
`lib/slink/accounts/authx.ex`），client id 是运行时值，不在扩展中保存。改动公钥会
导致扩展 ID 变化，必须同步更新服务端的 `AUTHX_SLINK_EXTENSION_REDIRECT_URIS`。

## 环境

见 `src/shared/environments.ts`：

| 环境 | API |
|---|---|
| 本地开发 | `http://localhost:4004` |
| 正式环境 | `https://slink2.fly.dev` |
| 本地生产 | `https://slink2.s` |

扩展只保存 Slink2 `origin`。Authx issuer、client id、authorize endpoint 与 scope
由该服务端的 `GET /api/extension/info` 返回；同一服务实例只返回自己的配置。
因此换 Authx 实例或重新注册 client 都不需要重新构建扩展。

`productionEnvironments` 供生产构建使用，`developmentEnvironments` 在开发构建中
额外提供本地开发环境。`https://slink2.s` 使用本地证书，需要在系统中信任本地 CA。

登录前必须成功取得 info；请求失败或 `auth.kind` 不是 `authx_oidc` 时直接报错，
不回退到任何内置配置。

## 检查

```sh
bun run check
WXT_UNPACKED=1 bun run build
```

> 注意：Svelte 组件即使是静态占位，也建议保留 `<script lang="ts">`，
> 否则 svelte-check 可能对 `.svelte` 导入报类型声明缺失。
