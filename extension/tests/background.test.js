import { beforeAll, beforeEach, describe, expect, test } from 'bun:test';

const storage = {};
const sessionStorage = {};
const createdWindows = [];
let listener;
let commandListener;
let authFlow;
let fetchHandler;
let tabQuery;
let badge = { text: '', color: '' };

const popupSender = { url: 'chrome-extension://test/popup.html' };
const origins = {
  development: 'http://localhost:4004',
  'local-production': 'https://slink2.s',
};
const authxOrigins = { development: 'http://localhost:4000' };
const extensionClientId = '00000000-0000-7000-8000-000000000006';
const redirectUri = 'https://test.chromiumapp.org/';

function extensionInfo(overrides = {}) {
  return {
    schema_version: 1,
    auth: {
      kind: 'authx_oidc',
      issuer: authxOrigins.development,
      authorization_endpoint: `${authxOrigins.development}/oidc/authorize`,
      client_id: extensionClientId,
      scopes: ['openid', 'email'],
      ...overrides,
    },
  };
}

function credentials(token) {
  return {
    token,
    keyId: `key-${token}`,
    email: `${token}@example.test`,
    expiresAt: '2030-01-01T00:00:00Z',
  };
}

function readStore(source, keys) {
  const list = Array.isArray(keys) ? keys : [keys];
  return Object.fromEntries(list.map((key) => [key, source[key]]));
}

function removeFrom(source, keys) {
  for (const key of Array.isArray(keys) ? keys : [keys]) {
    delete source[key];
  }
}

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

function send(message, sender = popupSender) {
  return new Promise((resolve) => {
    const async = listener(message, sender, resolve);
    if (async !== true) throw new Error('Expected an asynchronous response');
  });
}

beforeAll(async () => {
  Bun.env.DEV = 'true';

  globalThis.browser = {
    storage: {
      local: {
        setAccessLevel: async () => {},
        get: async (keys) => readStore(storage, keys),
        set: async (values) => Object.assign(storage, values),
        remove: async (keys) => removeFrom(storage, keys),
      },
      session: {
        get: async (keys) => readStore(sessionStorage, keys),
        set: async (values) => Object.assign(sessionStorage, values),
        remove: async (keys) => removeFrom(sessionStorage, keys),
      },
    },
    runtime: {
      getURL: (path) => `chrome-extension://test${path}`,
      onMessage: { addListener: (handler) => (listener = handler) },
    },
    identity: {
      getRedirectURL: () => redirectUri,
      launchWebAuthFlow: (options) => authFlow(options),
    },
    tabs: {
      query: () => tabQuery(),
      create: async () => undefined,
    },
    commands: {
      onCommand: { addListener: (handler) => (commandListener = handler) },
      getAll: async () => [{ name: 'collect-link', shortcut: 'Command+Shift+E' }],
    },
    action: {
      setBadgeText: async ({ text }) => (badge.text = text),
      setBadgeBackgroundColor: async ({ color }) => (badge.color = color),
    },
    windows: {
      create: async (options) => createdWindows.push(options),
    },
  };

  globalThis.defineBackground = (callback) => callback;
  globalThis.fetch = (...args) => fetchHandler(...args);

  const { default: background } = await import('../src/entrypoints/background.ts');
  background();
  await send({ type: 'get-environment' });
});

beforeEach(() => {
  for (const key of Object.keys(storage)) delete storage[key];
  for (const key of Object.keys(sessionStorage)) delete sessionStorage[key];
  createdWindows.length = 0;
  badge = { text: '', color: '' };
  tabQuery = async () => [{ id: 1, url: 'https://example.com/a', title: 'Example' }];
  authFlow = () => {
    throw new Error('Unexpected authorization');
  };
  fetchHandler = () => {
    throw new Error('Unexpected fetch');
  };
});

describe('service environment', () => {
  test('defaults to development and persists a valid choice', async () => {
    expect((await send({ type: 'get-environment' })).environment.id).toBe('development');

    expect(await send({ type: 'set-environment', id: 'local-production' })).toEqual({ ok: true });
    expect(storage.serviceEnvironment).toBe('local-production');
    expect((await send({ type: 'get-environment' })).environment.id).toBe('local-production');
  });

  test('rejects unknown environments and untrusted senders', async () => {
    expect(await send({ type: 'set-environment', id: 'nope' })).toEqual({
      ok: false,
      error: 'invalid',
    });

    expect(
      await send({ type: 'set-environment', id: 'local-production' }, { ...popupSender, tab: { id: 1 } }),
    ).toEqual({ ok: false, error: 'invalid' });

    expect(storage.serviceEnvironment).toBeUndefined();
  });

  test('checks connectivity against the OpenAPI endpoint', async () => {
    let requested;
    fetchHandler = async (url) => {
      requested = url;
      return new Response('{}', { status: 200 });
    };

    expect(await send({ type: 'check-connection', environmentId: 'development' })).toEqual({
      status: 'connected',
    });
    expect(requested.pathname).toBe('/api/json/open_api');
  });
});

describe('settings', () => {
  test('defaults to collect enabled and persists toggles', async () => {
    expect(await send({ type: 'get-settings' })).toEqual({
      collectEnabled: true,
      collectFormEnabled: false,
    });

    expect(await send({ type: 'set-collect-enabled', enabled: false })).toEqual({ ok: true });
    expect(storage.collectEnabled).toBe(false);
    expect(await send({ type: 'get-settings' })).toEqual({
      collectEnabled: false,
      collectFormEnabled: false,
    });
  });
});

describe('account authorization', () => {
  test('authorizes against Authx with PKCE, state and nonce', async () => {
    let authorizationUrl;
    let exchangeRequest;
    let infoUrl;

    authFlow = async ({ url }) => {
      authorizationUrl = new URL(url);
      const state = authorizationUrl.searchParams.get('state');
      return `${redirectUri}?code=code&state=${state}`;
    };

    fetchHandler = async (url, options) => {
      if (url.pathname === '/api/extension/info') {
        infoUrl = url;
        return jsonResponse(extensionInfo());
      }

      expect(url.pathname).toBe('/api/extension/authx');
      exchangeRequest = JSON.parse(options.body);
      return jsonResponse({
        token: 'slink_new',
        key_id: 'key-new',
        expires_at: '2030-01-01T00:00:00Z',
        user: { id: '1', email: 'person@example.test' },
      });
    };

    const result = await send({ type: 'connect-account', environmentId: 'development' });

    expect(result.ok).toBe(true);
    expect(infoUrl.origin).toBe(origins.development);
    expect(authorizationUrl.origin).toBe(authxOrigins.development);
    expect(authorizationUrl.pathname).toBe('/oidc/authorize');
    expect(authorizationUrl.searchParams.get('client_id')).toBe(extensionClientId);
    expect(authorizationUrl.searchParams.get('redirect_uri')).toBe(redirectUri);
    expect(authorizationUrl.searchParams.get('response_type')).toBe('code');
    expect(authorizationUrl.searchParams.get('scope')).toBe('openid email');
    expect(authorizationUrl.searchParams.get('code_challenge_method')).toBe('S256');
    expect(authorizationUrl.searchParams.get('code_challenge')).toBeTruthy();
    expect(authorizationUrl.searchParams.get('nonce')).toBeTruthy();

    expect(exchangeRequest).toMatchObject({
      code: 'code',
      state: authorizationUrl.searchParams.get('state'),
      nonce: authorizationUrl.searchParams.get('nonce'),
      redirect_uri: redirectUri,
    });
    expect(exchangeRequest.code_verifier).toBeTruthy();

    expect(storage[`credentials:${origins.development}`].token).toBe('slink_new');
    expect(Object.keys(sessionStorage)).toEqual([]);
  });

  test('uses the authorization endpoint and scopes returned by the service', async () => {
    let authorizationUrl;

    authFlow = async ({ url }) => {
      authorizationUrl = new URL(url);
      const state = authorizationUrl.searchParams.get('state');
      return `${redirectUri}?code=code&state=${state}`;
    };

    fetchHandler = async (url) => {
      if (url.pathname === '/api/extension/info') {
        return jsonResponse(
          extensionInfo({
            issuer: 'https://authx.example.test',
            authorization_endpoint: 'https://authx.example.test/custom/authorize',
            client_id: 'rotated-client-id',
            scopes: ['openid', 'email', 'profile'],
          }),
        );
      }

      return jsonResponse({
        token: 'slink_new',
        key_id: 'key-new',
        expires_at: '2030-01-01T00:00:00Z',
        user: { id: '1', email: 'person@example.test' },
      });
    };

    const result = await send({ type: 'connect-account', environmentId: 'development' });

    expect(result.ok).toBe(true);
    expect(authorizationUrl.origin).toBe('https://authx.example.test');
    expect(authorizationUrl.pathname).toBe('/custom/authorize');
    expect(authorizationUrl.searchParams.get('client_id')).toBe('rotated-client-id');
    expect(authorizationUrl.searchParams.get('scope')).toBe('openid email profile');
  });

  test('reports unconfigured login as a failure without starting authorization', async () => {
    await send({ type: 'set-environment', id: 'local-production' });

    fetchHandler = async (url) => {
      expect(url.origin).toBe(origins['local-production']);
      return jsonResponse({ schema_version: 1, auth: { kind: 'unconfigured' } });
    };

    expect(await send({ type: 'connect-account', environmentId: 'local-production' })).toEqual({
      ok: false,
      error: 'unconfigured',
    });
  });

  test('fails without authorization when the configuration is unavailable', async () => {
    fetchHandler = async () => {
      throw new Error('offline');
    };

    expect(await send({ type: 'connect-account', environmentId: 'development' })).toEqual({
      ok: false,
      error: 'unavailable',
    });
  });

  test('fails on an unknown provider or schema instead of falling back', async () => {
    fetchHandler = async () =>
      jsonResponse({ schema_version: 2, auth: { kind: 'authx_oidc' } });

    expect(await send({ type: 'connect-account', environmentId: 'development' })).toEqual({
      ok: false,
      error: 'unavailable',
    });

    fetchHandler = async () =>
      jsonResponse({ schema_version: 1, auth: { kind: 'broker' } });

    expect(await send({ type: 'connect-account', environmentId: 'development' })).toEqual({
      ok: false,
      error: 'unavailable',
    });
  });

  test('verifies a stored credential and clears it on 401', async () => {
    storage[`credentials:${origins.development}`] = credentials('dev');
    fetchHandler = async (url, options) => {
      expect(url.pathname).toBe('/api/extension/me');
      expect(options.headers.Authorization).toBe('Bearer dev');
      return jsonResponse({ id: '1', email: 'dev@example.test' });
    };

    expect(await send({ type: 'get-account', environmentId: 'development' })).toEqual({
      status: 'signed_in',
      email: 'dev@example.test',
    });

    fetchHandler = async () => new Response(null, { status: 401 });
    expect(await send({ type: 'get-account', environmentId: 'development' })).toEqual({
      status: 'signed_out',
    });
    expect(storage[`credentials:${origins.development}`]).toBeUndefined();
  });

  test('keeps the cached email when the service is offline', async () => {
    storage[`credentials:${origins.development}`] = credentials('dev');
    fetchHandler = async () => {
      throw new Error('offline');
    };

    expect(await send({ type: 'get-account', environmentId: 'development' })).toEqual({
      status: 'offline',
      email: 'dev@example.test',
    });
  });

  test('disconnect revokes and clears only the selected environment', async () => {
    storage[`credentials:${origins.development}`] = credentials('dev');
    storage[`credentials:${origins['local-production']}`] = credentials('local');

    fetchHandler = async (url, options) => {
      expect(url.pathname).toBe('/api/extension/session');
      expect(options.method).toBe('DELETE');
      expect(options.headers.Authorization).toBe('Bearer dev');
      return new Response(null, { status: 204 });
    };

    expect(await send({ type: 'disconnect-account', environmentId: 'development' })).toEqual({
      ok: true,
    });
    expect(storage[`credentials:${origins.development}`]).toBeUndefined();
    expect(storage[`credentials:${origins['local-production']}`].token).toBe('local');
  });
});

describe('shortcut collection', () => {
  test('returns the configured shortcut', async () => {
    expect(await send({ type: 'get-collect-shortcut' })).toEqual({ shortcut: 'Command+Shift+E' });
  });

  test('collects the current page and reports success', async () => {
    storage[`credentials:${origins.development}`] = credentials('dev');
    let request;

    fetchHandler = async (url, options) => {
      expect(url.pathname).toBe('/api/json/links/collect-url');
      expect(options.method).toBe('POST');
      request = JSON.parse(options.body);
      return jsonResponse({ link_id: 'link-1', action: 'created' }, 201);
    };

    await commandListener('collect-link');

    expect(request).toEqual({
      data: { url: 'https://example.com/a', link: { title: 'Example' } },
    });
    expect(badge.text).toBe('✓');
    expect(sessionStorage.lastCollectResult).toMatchObject({
      status: 'success',
      created: true,
      alreadyCollected: false,
    });
  });

  test('does nothing while collection is disabled', async () => {
    storage[`credentials:${origins.development}`] = credentials('dev');
    storage.collectEnabled = false;

    await commandListener('collect-link');

    expect(badge.text).toBe('off');
    expect(sessionStorage.lastCollectResult).toBeUndefined();
  });

  test('rejects pages that cannot be collected', async () => {
    storage[`credentials:${origins.development}`] = credentials('dev');
    tabQuery = async () => [{ id: 1, url: 'chrome://settings', title: 'Settings' }];

    await commandListener('collect-link');

    expect(badge.text).toBe('!');
    expect(sessionStorage.lastCollectResult).toMatchObject({
      status: 'error',
      reason: 'invalid_url',
    });
  });

  test('prompts for login when no credential is stored', async () => {
    await commandListener('collect-link');

    expect(createdWindows).toHaveLength(1);
    expect(createdWindows[0].url).toBe('chrome-extension://test/popup.html');
    expect(sessionStorage.lastCollectResult).toMatchObject({
      status: 'error',
      reason: 'signed_out',
    });
  });

  test('clears an invalid credential on 401', async () => {
    storage[`credentials:${origins.development}`] = credentials('dev');
    fetchHandler = async () => new Response(null, { status: 401 });

    await commandListener('collect-link');

    expect(storage[`credentials:${origins.development}`]).toBeUndefined();
    expect(sessionStorage.lastCollectResult).toMatchObject({
      status: 'error',
      reason: 'signed_out',
    });
  });

  test('reports a missing submission permission on 403', async () => {
    storage[`credentials:${origins.development}`] = credentials('dev');
    fetchHandler = async () => new Response(JSON.stringify({ errors: [] }), { status: 403 });

    await commandListener('collect-link');

    expect(sessionStorage.lastCollectResult).toMatchObject({
      status: 'error',
      reason: 'forbidden',
    });
  });

  test('reports an unavailable private link on 400', async () => {
    storage[`credentials:${origins.development}`] = credentials('dev');
    fetchHandler = async () =>
      jsonResponse({ errors: [{ detail: 'is not available' }] }, 400);

    await commandListener('collect-link');

    expect(sessionStorage.lastCollectResult).toMatchObject({
      status: 'error',
      reason: 'link_unavailable',
    });
  });

  test('records repeated collections as success', async () => {
    storage[`credentials:${origins.development}`] = credentials('dev');
    fetchHandler = async () =>
      jsonResponse({ link_id: 'link-1', action: 'already_collected' }, 201);

    await commandListener('collect-link');

    expect(sessionStorage.lastCollectResult).toMatchObject({
      status: 'success',
      created: false,
      alreadyCollected: true,
    });
  });
});
