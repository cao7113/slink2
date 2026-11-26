<script lang="ts">
  import { onMount } from 'svelte';
  import { environments, type Environment } from '../../shared/environments';
  import type {
    AccountState,
    ActionResult,
    AuthResult,
    ConnectionStatus,
    EnvironmentResult,
    ExtensionSettings,
    LastCollectResult,
    SetEnvironmentResult,
    ShortcutResult,
  } from '../../shared/messages';

  let environment = $state<Environment | null>(null);
  let environmentOptions = environments;
  let connection = $state<'checking' | ConnectionStatus>('checking');
  let settings = $state<ExtensionSettings>({ collectEnabled: true, collectFormEnabled: false });
  let account = $state<AccountState>({ status: 'signed_out' });
  let shortcut = $state<string | null>(null);
  let lastResult = $state<LastCollectResult>({ status: 'idle' });
  let busy = $state(false);
  let saving = $state(false);
  let error = $state('');
  let environmentError = $state('');
  let version = 0;

  onMount(() => {
    void refreshAll();

    const onStorageChanged = (changes: Record<string, unknown>, area: string) => {
      if (area === 'local') {
        if (changes.serviceEnvironment) void refreshAll();
        else if (changes.collectEnabled || changes.collectFormEnabled) void refreshSettings();
      }

      if (area === 'session' && changes.lastCollectResult) void refreshLastResult();
    };

    browser.storage.onChanged.addListener(onStorageChanged);
    return () => browser.storage.onChanged.removeListener(onStorageChanged);
  });

  let connectionText = $derived(
    connection === 'checking'
      ? '正在检查连接…'
      : connection === 'connected'
        ? '服务已连接'
        : connection === 'unconfigured'
          ? '当前环境未配置'
          : '无法连接服务',
  );

  let resultText = $derived.by(() => {
    if (lastResult.status === 'idle') return '';
    if (lastResult.status === 'success') {
      if (lastResult.alreadyCollected) return '已在收藏中';
      return lastResult.created ? '已创建并收藏' : '已加入收藏';
    }

    switch (lastResult.reason) {
      case 'signed_out':
        return '请先登录后再收藏';
      case 'forbidden':
        return '没有提交权限，请联系管理员';
      case 'link_unavailable':
        return '该链接暂不可收藏';
      case 'invalid_url':
        return '当前页面不支持收藏';
      case 'invalid_response':
        return '服务返回异常，请重试';
      case 'unavailable':
        return '服务不可达，请检查环境与网络';
      case 'disabled':
        return '收藏功能已关闭';
      default:
        return '收藏失败，请重试';
    }
  });

  let resultTone = $derived(
    lastResult.status === 'success'
      ? 'success'
      : lastResult.status === 'error'
        ? 'error'
        : 'idle',
  );

  async function send<T>(message: unknown): Promise<T> {
    return (await browser.runtime.sendMessage(message)) as T;
  }

  async function refreshAll() {
    const current = ++version;
    environmentError = '';
    connection = 'checking';

    try {
      const result = await send<EnvironmentResult>({ type: 'get-environment' });
      if (current !== version) return;
      if (!('environment' in result)) throw new Error('Environment unavailable');

      environment = result.environment;
      void refreshConnection(current);
      void refreshAccount(current);
      void refreshShortcut();
      void refreshSettings();
      void refreshLastResult();
    } catch (cause) {
      console.error('Unable to load the service environment:', cause);
      if (current === version) {
        environment = null;
        connection = 'offline';
        account = { status: 'offline' };
        environmentError = '无法读取服务环境，请重试。';
      }
    }
  }

  async function refreshConnection(current = version) {
    if (!environment) return;
    connection = 'checking';

    try {
      const result = await send<{ status: ConnectionStatus }>({
        type: 'check-connection',
        environmentId: environment.id,
      });
      if (current === version) connection = result.status;
    } catch (cause) {
      console.error('Unable to check the Slink service:', cause);
      if (current === version) connection = 'offline';
    }
  }

  async function refreshAccount(current = version) {
    if (!environment) return;

    try {
      const result = await send<AccountState>({
        type: 'get-account',
        environmentId: environment.id,
      });
      if (current === version) account = result;
    } catch (cause) {
      console.error('Unable to load the extension account:', cause);
      if (current === version) account = { status: 'offline' };
    }
  }

  async function refreshSettings() {
    try {
      settings = await send<ExtensionSettings>({ type: 'get-settings' });
    } catch (cause) {
      console.error('Unable to load extension settings:', cause);
    }
  }

  async function refreshShortcut() {
    try {
      shortcut = (await send<ShortcutResult>({ type: 'get-collect-shortcut' })).shortcut;
    } catch (cause) {
      console.error('Unable to load the collect shortcut:', cause);
    }
  }

  async function refreshLastResult() {
    try {
      lastResult = await send<LastCollectResult>({ type: 'get-last-collect-result' });
    } catch (cause) {
      console.error('Unable to load the last collect result:', cause);
    }
  }

  async function changeEnvironment(event: Event) {
    const id = (event.currentTarget as HTMLSelectElement).value;
    busy = true;
    environmentError = '';

    try {
      const result = await send<SetEnvironmentResult>({ type: 'set-environment', id });
      if (!result.ok) {
        environmentError = '切换环境失败，请重试。';
        return;
      }

      await refreshAll();
    } catch (cause) {
      console.error('Unable to change the service environment:', cause);
      environmentError = '切换环境失败，请重试。';
      await refreshAll();
    } finally {
      busy = false;
    }
  }

  async function toggleCollect() {
    saving = true;
    error = '';
    const nextEnabled = !settings.collectEnabled;

    try {
      await send({ type: 'set-collect-enabled', enabled: nextEnabled });
      settings = { ...settings, collectEnabled: nextEnabled };
    } catch (cause) {
      console.error('Unable to save collect setting:', cause);
      error = '保存设置失败，请重试。';
    } finally {
      saving = false;
    }
  }

  async function connectAccount() {
    if (!environment) return;
    const current = version;
    busy = true;
    error = '';

    try {
      const result = await send<AuthResult>({
        type: 'connect-account',
        environmentId: environment.id,
      });
      if (current !== version) return;

      if (!result.ok) {
        error =
          result.error === 'unconfigured'
            ? '当前环境尚未配置 Authx 客户端。'
            : result.error === 'unavailable'
              ? '无法连接服务，请稍后重试。'
              : '登录失败，请重新尝试。';
        return;
      }

      account = result.account;
      void refreshConnection();
    } catch (cause) {
      console.error('Extension account authorization failed:', cause);
      if (current === version) error = '登录已取消或连接失败，请重试。';
    } finally {
      busy = false;
    }
  }

  async function disconnectAccount() {
    if (!environment) return;
    const current = version;
    busy = true;
    error = '';

    try {
      const result = await send<ActionResult>({
        type: 'disconnect-account',
        environmentId: environment.id,
      });
      if (current !== version) return;

      if (result.ok) {
        account = { status: 'signed_out' };
        lastResult = { status: 'idle' };
      } else {
        error =
          result.error === 'unavailable'
            ? '无法连接服务，凭据尚未撤销。请稍后重试。'
            : '退出失败，凭据尚未撤销。请重试。';
      }
    } catch (cause) {
      console.error('Extension account disconnect failed:', cause);
      if (current === version) error = '退出失败，凭据尚未撤销。请重试。';
    } finally {
      busy = false;
    }
  }

  async function openShortcutSettings() {
    error = '';

    try {
      await browser.tabs.create({ url: 'chrome://extensions/shortcuts' });
    } catch (cause) {
      console.error('Unable to open the shortcut settings page:', cause);
      error = '无法打开快捷键设置页。';
    }
  }
</script>

<main class="panel">
  <header class="brand">
    <span class="mark" aria-hidden="true">S</span>
    <div>
      <p class="eyebrow">SLINK</p>
      <h1>网址收藏</h1>
    </div>
  </header>

  <section class="card" aria-labelledby="environment-title">
    <div class="card-head">
      <h2 id="environment-title">服务环境</h2>
      <span
        class:connected={connection === 'connected'}
        class:offline={connection === 'offline'}
        class="status-dot"
        aria-hidden="true"
      ></span>
    </div>

    <select
      id="service-environment"
      class="environment-select"
      value={environment?.id ?? ''}
      disabled={busy || !environment}
      onchange={changeEnvironment}
    >
      {#if !environment}<option value="">正在读取环境…</option>{/if}
      {#each environmentOptions as option (option.id)}
        <option value={option.id}>{option.label} · {option.apiBaseUrl}</option>
      {/each}
    </select>

    <p class="status-text">{connectionText}</p>

    <button
      class="text-button"
      type="button"
      disabled={connection === 'checking' || !environment}
      onclick={() => (environment ? refreshConnection() : refreshAll())}
    >
      重新检查
    </button>
  </section>

  <section class="card" aria-labelledby="collect-title">
    <div class="row">
      <div class="row-copy">
        <h2 id="collect-title">收藏当前网页</h2>
        <p>{settings.collectEnabled ? '快捷键收藏已开启' : '已暂停，快捷键不会生效'}</p>
      </div>
      <button
        class:enabled={settings.collectEnabled}
        class="switch"
        type="button"
        role="switch"
        aria-checked={settings.collectEnabled}
        aria-label="启用网址收藏"
        disabled={saving}
        onclick={toggleCollect}
      >
        <span></span>
      </button>
    </div>

    <div class="row divider">
      <div class="row-copy">
        <h2>收藏时弹出表单</h2>
        <p>可编辑标题与标签（即将支持）</p>
      </div>
      <button
        class="switch"
        type="button"
        role="switch"
        aria-checked={false}
        aria-label="收藏时弹出表单"
        disabled
      >
        <span></span>
      </button>
    </div>

    <div class="shortcut-row">
      <span class="shortcut-label">快捷键</span>
      <kbd>{shortcut ?? '未设置'}</kbd>
      <button class="text-button" type="button" onclick={openShortcutSettings}>修改</button>
    </div>
  </section>

  <section class="card account" aria-live="polite">
    <div>
      <h2>Slink 账号</h2>
      {#if account.status === 'signed_in'}
        <p>已登录：{account.email}</p>
      {:else if account.status === 'offline' && account.email}
        <p>{account.email} · 服务暂时离线</p>
      {:else if account.status === 'offline'}
        <p>无法验证账号状态，请检查服务连接。</p>
      {:else}
        <p>登录后即可收藏网页。</p>
      {/if}
    </div>

    {#if account.status === 'signed_in' || (account.status === 'offline' && account.email)}
      <button
        class="button secondary"
        type="button"
        disabled={busy || !environment}
        onclick={disconnectAccount}
      >
        退出登录
      </button>
    {:else}
      <button
        class="button"
        type="button"
        disabled={busy || !environment}
        onclick={connectAccount}
      >
        {busy ? '连接中…' : '登录连接'}
      </button>
    {/if}
  </section>

  {#if lastResult.status !== 'idle'}
    <p class:success={resultTone === 'success'} class:error={resultTone === 'error'} class="result">
      {resultText}
    </p>
  {/if}

  {#if environmentError}
    <p class="message error" role="alert">{environmentError}</p>
  {/if}

  {#if error}
    <p class="message error" role="alert">{error}</p>
  {/if}

  <footer>收藏会保存到你的 Slink 账号</footer>
</main>

<style>
  .panel {
    width: 380px;
    padding: 20px;
    display: grid;
    gap: 14px;
  }

  .brand {
    display: flex;
    align-items: center;
    gap: 12px;
  }

  .mark {
    width: 40px;
    height: 40px;
    display: grid;
    place-items: center;
    border-radius: 12px;
    background: linear-gradient(135deg, #3b82f6, #6366f1);
    color: #fff;
    font-size: 20px;
    font-weight: 700;
    box-shadow: 0 8px 20px rgba(59, 130, 246, 0.32);
  }

  .eyebrow {
    margin: 0 0 2px;
    font-size: 10px;
    font-weight: 700;
    letter-spacing: 0.16em;
    color: #64748b;
  }

  h1 {
    margin: 0;
    font-size: 18px;
    font-weight: 650;
    letter-spacing: -0.01em;
  }

  h2 {
    margin: 0;
    font-size: 13px;
    font-weight: 600;
  }

  .card {
    padding: 14px;
    border-radius: 14px;
    border: 1px solid rgba(15, 23, 42, 0.08);
    background: rgba(255, 255, 255, 0.78);
    box-shadow: 0 1px 2px rgba(15, 23, 42, 0.04);
    display: grid;
    gap: 10px;
  }

  .card-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
  }

  .status-dot {
    width: 8px;
    height: 8px;
    border-radius: 999px;
    background: #cbd5e1;
    box-shadow: 0 0 0 4px rgba(148, 163, 184, 0.14);
  }

  .status-dot.connected {
    background: #22c55e;
    box-shadow: 0 0 0 4px rgba(34, 197, 94, 0.14);
  }

  .status-dot.offline {
    background: #ef4444;
    box-shadow: 0 0 0 4px rgba(239, 68, 68, 0.14);
  }

  .environment-select {
    width: 100%;
    padding: 8px 10px;
    border-radius: 10px;
    border: 1px solid rgba(15, 23, 42, 0.12);
    background: #fff;
    font-size: 12px;
    color: inherit;
  }

  .environment-select:disabled {
    opacity: 0.6;
  }

  .status-text,
  .row-copy p,
  .account p {
    margin: 0;
    font-size: 12px;
    line-height: 1.5;
    color: #64748b;
  }

  .text-button {
    justify-self: start;
    padding: 0;
    border: none;
    background: none;
    color: #3b82f6;
    font-size: 12px;
    font-weight: 600;
    cursor: pointer;
    transition: color 150ms ease;
  }

  .text-button:hover:not(:disabled) {
    color: #2563eb;
  }

  .text-button:disabled {
    color: #94a3b8;
    cursor: not-allowed;
  }

  .row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 16px;
  }

  .row.divider {
    padding-top: 12px;
    border-top: 1px solid rgba(15, 23, 42, 0.06);
  }

  .row-copy {
    display: grid;
    gap: 3px;
  }

  .switch {
    flex: none;
    width: 40px;
    height: 22px;
    padding: 2px;
    border: none;
    border-radius: 999px;
    background: #cbd5e1;
    cursor: pointer;
    transition: background 180ms ease;
  }

  .switch span {
    display: block;
    width: 18px;
    height: 18px;
    border-radius: 999px;
    background: #fff;
    box-shadow: 0 1px 3px rgba(15, 23, 42, 0.22);
    transition: transform 180ms ease;
  }

  .switch.enabled {
    background: linear-gradient(135deg, #3b82f6, #6366f1);
  }

  .switch.enabled span {
    transform: translateX(18px);
  }

  .switch:disabled {
    opacity: 0.5;
    cursor: not-allowed;
  }

  .shortcut-row {
    display: flex;
    align-items: center;
    gap: 10px;
    padding-top: 12px;
    border-top: 1px solid rgba(15, 23, 42, 0.06);
    font-size: 12px;
  }

  .shortcut-label {
    color: #64748b;
  }

  kbd {
    padding: 2px 7px;
    border-radius: 6px;
    border: 1px solid rgba(15, 23, 42, 0.12);
    background: rgba(148, 163, 184, 0.12);
    font-family: inherit;
    font-size: 11px;
    font-weight: 600;
  }

  .shortcut-row .text-button {
    margin-left: auto;
  }

  .account {
    grid-template-columns: 1fr auto;
    align-items: center;
  }

  .account h2 {
    margin-bottom: 3px;
  }

  .button {
    padding: 8px 14px;
    border: none;
    border-radius: 10px;
    background: linear-gradient(135deg, #3b82f6, #6366f1);
    color: #fff;
    font-size: 12px;
    font-weight: 600;
    cursor: pointer;
    transition:
      transform 150ms ease,
      box-shadow 150ms ease,
      opacity 150ms ease;
    box-shadow: 0 6px 16px rgba(59, 130, 246, 0.28);
  }

  .button:hover:not(:disabled) {
    transform: translateY(-1px);
    box-shadow: 0 8px 20px rgba(59, 130, 246, 0.34);
  }

  .button.secondary {
    background: rgba(148, 163, 184, 0.18);
    color: inherit;
    box-shadow: none;
  }

  .button:disabled {
    opacity: 0.55;
    cursor: not-allowed;
    transform: none;
  }

  .result,
  .message {
    margin: 0;
    padding: 9px 12px;
    border-radius: 10px;
    font-size: 12px;
    line-height: 1.5;
  }

  .result.success {
    background: rgba(34, 197, 94, 0.12);
    color: #15803d;
  }

  .result.error,
  .message.error {
    background: rgba(239, 68, 68, 0.1);
    color: #b91c1c;
  }

  footer {
    padding-top: 2px;
    text-align: center;
    font-size: 11px;
    color: #94a3b8;
  }

  @media (prefers-color-scheme: dark) {
    .card {
      border-color: rgba(148, 163, 184, 0.14);
      background: rgba(30, 41, 59, 0.55);
    }

    .environment-select {
      border-color: rgba(148, 163, 184, 0.2);
      background: rgba(15, 23, 42, 0.6);
      color: inherit;
    }

    .eyebrow,
    .status-text,
    .row-copy p,
    .account p,
    .shortcut-label {
      color: #94a3b8;
    }

    .switch {
      background: #475569;
    }

    kbd {
      border-color: rgba(148, 163, 184, 0.2);
      background: rgba(148, 163, 184, 0.16);
    }

    .result.success {
      color: #4ade80;
    }

    .result.error,
    .message.error {
      color: #fca5a5;
    }
  }
</style>
