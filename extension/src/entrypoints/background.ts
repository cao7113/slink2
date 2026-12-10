import {
  defaultEnvironment,
  findEnvironment,
  type Environment,
} from '../shared/environments';
import { loadExtensionInfo } from '../shared/extension-info';
import {
  credentialsKey,
  isCredentials,
  isExpired,
  type Credentials,
} from '../shared/credentials';
import {
  isExtensionMessage,
  isLastCollectResult,
  type AccountState,
  type ActionResult,
  type AuthResult,
  type CollectError,
  type ConnectionStatus,
  type EnvironmentResult,
  type ExtensionMessage,
  type ExtensionSettings,
  type LastCollectResult,
  type SetEnvironmentResult,
  type ShortcutResult,
} from '../shared/messages';
import { isCollectableUrl, pageTitle } from '../shared/url';

const environmentStorageKey = 'serviceEnvironment';
const collectEnabledKey = 'collectEnabled';
const collectFormEnabledKey = 'collectFormEnabled';
const lastCollectResultKey = 'lastCollectResult';

const collectCommand = 'collect-link';

type MessageSender = {
  url?: string;
  tab?: unknown;
};

type PendingAuthRequest = {
  verifier: string;
  state: string;
  nonce: string;
  redirectUri: string;
};

type TokenResponse = {
  token: string;
  key_id: string;
  expires_at: string;
  user: { id: string; email: string };
};

type CollectAction = 'created' | 'collected' | 'already_collected';

type CollectResponse = {
  link_id: string;
  action: CollectAction;
};

type CollectOutcome =
  | { ok: true; created: boolean; alreadyCollected: boolean }
  | { ok: false; error: CollectError };

const trustedStorageReady = (async () => {
  try {
    const local = browser.storage.local as unknown as {
      setAccessLevel?: (options: { accessLevel: string }) => Promise<void>;
    };

    await local.setAccessLevel?.({ accessLevel: 'TRUSTED_CONTEXTS' });
    return true;
  } catch (error) {
    console.error('Unable to restrict extension storage access:', error);
    return false;
  }
})();

export default defineBackground(() => {
  browser.runtime.onMessage.addListener((message, sender, sendResponse) => {
    if (!isExtensionMessage(message)) return;

    handleMessage(message, sender).then(sendResponse, (error: unknown) => {
      console.error('Slink Collector message failed:', error);
      sendResponse({ error: 'unavailable' });
    });

    return true;
  });

  browser.commands.onCommand.addListener((command) => {
    if (command === collectCommand) return collectCurrentTab();
  });
});

async function handleMessage(message: ExtensionMessage, sender: MessageSender): Promise<unknown> {
  switch (message.type) {
    case 'get-environment':
      return { environment: await getEnvironment() } satisfies EnvironmentResult;

    case 'set-environment':
      return setEnvironment(message.id, sender);

    case 'get-settings':
      return getSettings();

    case 'set-collect-enabled':
      await setSetting(collectEnabledKey, message.enabled);
      return { ok: true };

    case 'set-collect-form-enabled':
      await setSetting(collectFormEnabledKey, message.enabled);
      return { ok: true };

    case 'check-connection':
      try {
        const environment = await resolveEnvironment(message.environmentId);
        return { status: await checkConnection(environment) };
      } catch {
        return { status: 'offline' } satisfies { status: ConnectionStatus };
      }

    case 'get-account':
      try {
        const environment = await resolveEnvironment(message.environmentId);
        return await getAccount(environment);
      } catch {
        return { status: 'offline' } satisfies AccountState;
      }

    case 'connect-account':
      try {
        const environment = await resolveEnvironment(message.environmentId);
        return await connectAccount(environment);
      } catch (error) {
        console.error('Unable to connect extension account:', error);
        return { ok: false, error: 'failed' } satisfies AuthResult;
      }

    case 'disconnect-account':
      try {
        const environment = await resolveEnvironment(message.environmentId);
        return await disconnectAccount(environment);
      } catch (error) {
        console.error('Unable to disconnect extension account:', error);
        return { ok: false, error: 'unavailable' } satisfies ActionResult;
      }

    case 'get-collect-shortcut':
      return { shortcut: await getShortcut() } satisfies ShortcutResult;

    case 'get-last-collect-result':
      return getLastResult();
  }
}

function isTrustedSender(sender: MessageSender): boolean {
  return (
    typeof sender.url === 'string' &&
    !sender.tab &&
    sender.url.startsWith(browser.runtime.getURL('/'))
  );
}

async function resolveEnvironment(environmentId: string): Promise<Environment> {
  const environment = findEnvironment(environmentId);
  if (!environment) throw new Error('Unknown service environment');

  const current = await getEnvironment();
  if (current.id !== environment.id) throw new Error('Service environment changed');

  return environment;
}

async function getEnvironment(): Promise<Environment> {
  const stored = await browser.storage.local.get(environmentStorageKey);
  const environment = findEnvironment(
    typeof stored[environmentStorageKey] === 'string'
      ? (stored[environmentStorageKey] as string)
      : null,
  );

  return environment ?? defaultEnvironment;
}

async function setEnvironment(id: string, sender: MessageSender): Promise<SetEnvironmentResult> {
  if (!isTrustedSender(sender)) return { ok: false, error: 'invalid' };

  const environment = findEnvironment(id);
  if (!environment) return { ok: false, error: 'invalid' };

  await browser.storage.local.set({ [environmentStorageKey]: environment.id });
  return { ok: true };
}

async function getSettings(): Promise<ExtensionSettings> {
  const stored = await browser.storage.local.get([collectEnabledKey, collectFormEnabledKey]);

  return {
    collectEnabled: stored[collectEnabledKey] !== false,
    collectFormEnabled: stored[collectFormEnabledKey] === true,
  };
}

async function setSetting(key: string, enabled: boolean): Promise<void> {
  await browser.storage.local.set({ [key]: enabled });
}

async function checkConnection(environment: Environment): Promise<ConnectionStatus> {
  try {
    const response = await fetch(new URL('/api/json/open_api', environment.origin), {
      redirect: 'error',
      signal: AbortSignal.timeout(3000),
    });

    return response.ok ? 'connected' : 'offline';
  } catch (error) {
    console.error('Unable to reach Slink service:', error);
    return 'offline';
  }
}

async function readCredentials(origin: string): Promise<Credentials | null> {
  const key = credentialsKey(origin);
  const stored = await browser.storage.local.get(key);
  const value = stored[key];

  if (value === undefined) return null;
  if (!isCredentials(value)) throw new Error('Invalid extension credentials');

  return value;
}

async function writeCredentials(origin: string, credentials: Credentials): Promise<void> {
  await browser.storage.local.set({ [credentialsKey(origin)]: credentials });
}

async function clearCredentials(origin: string): Promise<void> {
  await browser.storage.local.remove(credentialsKey(origin));
}

async function getAccount(environment: Environment): Promise<AccountState> {
  const credentials = await readCredentials(environment.origin);
  if (!credentials) return { status: 'signed_out' };

  if (isExpired(credentials)) {
    await clearCredentials(environment.origin);
    return { status: 'signed_out' };
  }

  try {
    const response = await fetch(new URL('/api/extension/me', environment.origin), {
      headers: { Authorization: `Bearer ${credentials.token}` },
      redirect: 'error',
      signal: AbortSignal.timeout(5000),
    });

    if (response.status === 401) {
      await clearCredentials(environment.origin);
      return { status: 'signed_out' };
    }

    if (!response.ok) return { status: 'offline', email: credentials.email };

    const body: unknown = await response.json();
    if (!isAccountResponse(body)) return { status: 'offline', email: credentials.email };

    return { status: 'signed_in', email: body.email };
  } catch (error) {
    console.error('Unable to verify extension account:', error);
    return { status: 'offline', email: credentials.email };
  }
}

function pendingAuthKey(origin: string): string {
  return `authRequest:${origin}`;
}

async function savePendingAuth(
  origin: string,
  request: PendingAuthRequest,
): Promise<void> {
  await browser.storage.session.set({ [pendingAuthKey(origin)]: request });
}

async function readPendingAuth(origin: string): Promise<PendingAuthRequest> {
  const key = pendingAuthKey(origin);
  const stored = await browser.storage.session.get(key);
  const value = stored[key];

  if (!isPendingAuthRequest(value)) throw new Error('Invalid pending authorization request');

  return value;
}

async function removePendingAuth(origin: string): Promise<void> {
  await browser.storage.session.remove(pendingAuthKey(origin));
}

async function connectAccount(environment: Environment): Promise<AuthResult> {
  // Always ask the service for provider configuration: a re-registered Authx
  // client must not leave the extension holding a stale client id.
  const info = await loadExtensionInfo(environment);

  if (info.kind === 'unconfigured') {
    console.error('Login is not configured for this environment');
    return { ok: false, error: 'unconfigured' };
  }

  if (info.kind !== 'authx_oidc') {
    console.error('Unable to load the provider configuration for this environment');
    return { ok: false, error: 'unavailable' };
  }

  const { authorizationEndpoint, clientId, scopes } = info.authx;

  const verifier = randomToken(32);
  const challenge = await codeChallenge(verifier);
  const state = randomToken(32);
  const nonce = randomToken(32);
  const redirectUri = browser.identity.getRedirectURL();

  await savePendingAuth(environment.origin, { verifier, state, nonce, redirectUri });

  const authorizationUrl = new URL(authorizationEndpoint);
  authorizationUrl.searchParams.set('client_id', clientId);
  authorizationUrl.searchParams.set('redirect_uri', redirectUri);
  authorizationUrl.searchParams.set('response_type', 'code');
  authorizationUrl.searchParams.set('scope', scopes.join(' '));
  authorizationUrl.searchParams.set('state', state);
  authorizationUrl.searchParams.set('nonce', nonce);
  authorizationUrl.searchParams.set('code_challenge', challenge);
  authorizationUrl.searchParams.set('code_challenge_method', 'S256');

  let callbackUrl: string | undefined;

  try {
    callbackUrl = await browser.identity.launchWebAuthFlow({
      url: authorizationUrl.toString(),
      interactive: true,
    });
  } catch (error) {
    await removePendingAuth(environment.origin);
    throw error;
  }

  if (!callbackUrl) {
    await removePendingAuth(environment.origin);
    return { ok: false, error: 'failed' };
  }

  const callback = new URL(callbackUrl);
  const expected = new URL(redirectUri);
  const code = callback.searchParams.get('code');

  if (
    callback.origin !== expected.origin ||
    callback.pathname !== expected.pathname ||
    callback.searchParams.get('state') !== state ||
    !code
  ) {
    console.error('Extension authorization callback did not match the request');
    await removePendingAuth(environment.origin);
    return { ok: false, error: 'failed' };
  }

  // The service worker may be recycled while the auth window is open, so keep
  // the request in session storage and verify it still matches what we sent.
  const pending = await readPendingAuth(environment.origin);
  if (pending.state !== state || pending.nonce !== nonce || pending.verifier !== verifier) {
    console.error('Pending Authx request changed while authorization was in progress');
    await removePendingAuth(environment.origin);
    return { ok: false, error: 'failed' };
  }

  return exchangeAuthxCode(environment, {
    code,
    state,
    nonce,
    verifier,
    redirectUri,
  });
}

async function exchangeAuthxCode(
  environment: Environment,
  request: { code: string; state: string; nonce: string; verifier: string; redirectUri: string },
): Promise<AuthResult> {
  try {
    const response = await fetch(new URL('/api/extension/authx', environment.origin), {
      method: 'POST',
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: request.code,
        state: request.state,
        nonce: request.nonce,
        code_verifier: request.verifier,
        redirect_uri: request.redirectUri,
      }),
      redirect: 'error',
      signal: AbortSignal.timeout(5000),
    });

    if (!response.ok) {
      console.error('Extension Authx exchange failed:', response.status);
      return { ok: false, error: 'failed' };
    }

    const body: unknown = await response.json();
    if (!isTokenResponse(body)) return { ok: false, error: 'failed' };

    await writeCredentials(environment.origin, {
      token: body.token,
      keyId: body.key_id,
      email: body.user.email,
      expiresAt: body.expires_at,
    });

    return { ok: true, account: { status: 'signed_in', email: body.user.email } };
  } catch (error) {
    console.error('Unable to exchange extension authorization code:', error);
    return { ok: false, error: 'unavailable' };
  } finally {
    await removePendingAuth(environment.origin).catch(() => undefined);
  }
}

async function disconnectAccount(environment: Environment): Promise<ActionResult> {
  const credentials = await readCredentials(environment.origin);
  if (!credentials) return { ok: true };

  try {
    const response = await fetch(new URL('/api/extension/session', environment.origin), {
      method: 'DELETE',
      headers: {
        Accept: 'application/json',
        'Content-Type': 'application/json',
        Authorization: `Bearer ${credentials.token}`,
      },
      body: JSON.stringify({ key_id: credentials.keyId }),
      redirect: 'error',
      signal: AbortSignal.timeout(5000),
    });

    if (response.status === 204 || response.status === 401) {
      await clearCredentials(environment.origin);
      return { ok: true };
    }

    if (!response.ok) return { ok: false, error: 'failed' };

    await clearCredentials(environment.origin);
    return { ok: true };
  } catch (error) {
    console.error('Unable to revoke extension credentials:', error);
    return { ok: false, error: 'unavailable' };
  }
}

async function getShortcut(): Promise<string | null> {
  try {
    const commands = await browser.commands.getAll();
    return commands.find((command) => command.name === collectCommand)?.shortcut ?? null;
  } catch (error) {
    console.error('Unable to read extension shortcuts:', error);
    return null;
  }
}

let collecting = false;

async function collectCurrentTab(): Promise<void> {
  if (collecting) return;
  collecting = true;

  try {
    if (!(await getSettings()).collectEnabled) {
      await setBadge('off', '#64748b');
      return;
    }

    const environment = await getEnvironment();
    const credentials = await readCredentials(environment.origin);

    if (!credentials || isExpired(credentials)) {
      if (credentials) await clearCredentials(environment.origin);
      await recordResult({ status: 'error', reason: 'signed_out', at: nowIso() });
      await setBadge('!', '#ef4444');
      await openPopupWindow();
      return;
    }

    const [tab] = await browser.tabs.query({ active: true, currentWindow: true });
    const url = tab?.url;

    if (!isCollectableUrl(url)) {
      await recordResult({ status: 'error', reason: 'invalid_url', at: nowIso() });
      await setBadge('!', '#ef4444');
      return;
    }

    const title = pageTitle(tab?.title, url);

    await setBadge('…', '#3b82f6');
    const outcome = await collectLink(environment, credentials, url, title);

    if (!outcome.ok) {
      await recordResult({ status: 'error', reason: outcome.error, at: nowIso() });
      await setBadge('!', '#ef4444');
      return;
    }

    await recordResult({
      status: 'success',
      created: outcome.created,
      alreadyCollected: outcome.alreadyCollected,
      at: nowIso(),
    });
    await flashBadge('✓', '#22c55e');
  } catch (error) {
    console.error('Unable to collect the current page:', error);
    await recordResult({ status: 'error', reason: 'unavailable', at: nowIso() });
    await setBadge('!', '#ef4444');
  } finally {
    collecting = false;
  }
}

async function collectLink(
  environment: Environment,
  credentials: Credentials,
  url: string,
  title: string,
): Promise<CollectOutcome> {
  let response: Response;

  try {
    response = await fetch(new URL('/api/json/links/collect-url', environment.origin), {
      method: 'POST',
      headers: {
        Accept: 'application/vnd.api+json',
        'Content-Type': 'application/vnd.api+json',
        Authorization: `Bearer ${credentials.token}`,
      },
      // title goes into link params: it seeds the shared title on creation only.
      // No user_link params for the shortcut — personal notes come from the form (phase 2).
      body: JSON.stringify({ data: { url, link: { title } } }),
      redirect: 'error',
      signal: AbortSignal.timeout(5000),
    });
  } catch (error) {
    console.error('Unable to reach Slink collect endpoint:', error);
    return { ok: false, error: 'unavailable' };
  }

  if (response.status === 401) {
    await clearCredentials(environment.origin);
    return { ok: false, error: 'signed_out' };
  }

  if (response.status === 403) {
    return { ok: false, error: 'forbidden' };
  }

  if (response.status === 400) {
    const detail = await readErrorDetail(response);
    return {
      ok: false,
      error: detail?.includes('not available') ? 'link_unavailable' : 'invalid_url',
    };
  }

  if (!response.ok) {
    console.error('Slink collect endpoint returned an unsuccessful status:', response.status);
    return { ok: false, error: 'failed' };
  }

  const body: unknown = await response.json().catch(() => null);
  if (!isCollectResponse(body)) {
    console.error('Slink collect endpoint returned an invalid response');
    return { ok: false, error: 'invalid_response' };
  }

  return {
    ok: true,
    created: body.action === 'created',
    alreadyCollected: body.action === 'already_collected',
  };
}

async function readErrorDetail(response: Response): Promise<string | null> {
  try {
    const body: unknown = await response.json();
    if (typeof body !== 'object' || body === null) return null;

    const errors = (body as Record<string, unknown>).errors;
    if (!Array.isArray(errors) || errors.length === 0) return null;

    const first = errors[0];
    if (typeof first !== 'object' || first === null) return null;

    const detail = (first as Record<string, unknown>).detail;
    return typeof detail === 'string' ? detail : null;
  } catch {
    return null;
  }
}

async function recordResult(result: LastCollectResult): Promise<void> {
  try {
    await browser.storage.session.set({ [lastCollectResultKey]: result });
  } catch (error) {
    console.error('Unable to record the last collect result:', error);
  }
}

async function getLastResult(): Promise<LastCollectResult> {
  try {
    const stored = await browser.storage.session.get(lastCollectResultKey);
    const value = stored[lastCollectResultKey];
    return isLastCollectResult(value) ? value : { status: 'idle' };
  } catch {
    return { status: 'idle' };
  }
}

async function setBadge(text: string, color: string): Promise<void> {
  try {
    const action = browser.action as unknown as {
      setBadgeText?: (details: { text: string }) => Promise<void>;
      setBadgeBackgroundColor?: (details: { color: string }) => Promise<void>;
    };

    await action.setBadgeText?.({ text });
    await action.setBadgeBackgroundColor?.({ color });
  } catch (error) {
    console.error('Unable to update the extension badge:', error);
  }
}

async function flashBadge(text: string, color: string): Promise<void> {
  await setBadge(text, color);
  setTimeout(() => {
    void setBadge('', color);
  }, 2000);
}

async function openPopupWindow(): Promise<void> {
  try {
    await browser.windows.create({
      url: browser.runtime.getURL('/popup.html'),
      type: 'popup',
      width: 380,
      height: 560,
    });
  } catch (error) {
    console.error('Unable to open the extension popup window:', error);
  }
}

function nowIso(): string {
  return new Date().toISOString();
}

function isAccountResponse(value: unknown): value is { id: string; email: string } {
  if (typeof value !== 'object' || value === null) return false;

  const body = value as Record<string, unknown>;
  return typeof body.id === 'string' && typeof body.email === 'string';
}

function isTokenResponse(value: unknown): value is TokenResponse {
  if (typeof value !== 'object' || value === null) return false;

  const body = value as Record<string, unknown>;
  const user = body.user;
  if (typeof user !== 'object' || user === null) return false;

  return (
    typeof body.token === 'string' &&
    typeof body.key_id === 'string' &&
    typeof body.expires_at === 'string' &&
    typeof (user as Record<string, unknown>).email === 'string'
  );
}

function isCollectAction(value: unknown): value is CollectAction {
  return value === 'created' || value === 'collected' || value === 'already_collected';
}

function isCollectResponse(value: unknown): value is CollectResponse {
  if (typeof value !== 'object' || value === null) return false;

  const body = value as Record<string, unknown>;
  return typeof body.link_id === 'string' && isCollectAction(body.action);
}
function isPendingAuthRequest(value: unknown): value is PendingAuthRequest {
  if (typeof value !== 'object' || value === null) return false;

  const request = value as Record<string, unknown>;
  return (
    typeof request.verifier === 'string' &&
    typeof request.state === 'string' &&
    typeof request.nonce === 'string' &&
    typeof request.redirectUri === 'string'
  );
}

function randomToken(byteLength: number): string {
  const bytes = crypto.getRandomValues(new Uint8Array(byteLength));
  return btoa(String.fromCharCode(...bytes))
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replaceAll('=', '');
}

async function codeChallenge(verifier: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier));
  return btoa(String.fromCharCode(...new Uint8Array(digest)))
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replaceAll('=', '');
}
