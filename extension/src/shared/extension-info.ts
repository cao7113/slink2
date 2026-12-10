import type { Environment } from './environments';

export type ExtensionAuthxConfig = {
  issuer: string;
  authorizationEndpoint: string;
  clientId: string;
  scopes: string[];
};

// The service is the only source of provider configuration. `unconfigured`
// means the service is reachable but login is not enabled; `unavailable` means
// no usable configuration could be obtained and login must not be attempted.
export type ExtensionInfo =
  | { kind: 'authx_oidc'; authx: ExtensionAuthxConfig }
  | { kind: 'unconfigured' }
  | { kind: 'unavailable' };

export async function loadExtensionInfo(environment: Environment): Promise<ExtensionInfo> {
  let response: Response;

  try {
    response = await fetch(new URL('/api/extension/info', environment.origin), {
      headers: { Accept: 'application/json' },
      redirect: 'error',
      signal: AbortSignal.timeout(5000),
    });
  } catch (error) {
    console.error('Unable to load Slink extension configuration:', error);
    return { kind: 'unavailable' };
  }

  if (!response.ok) {
    console.error('Slink extension configuration request failed:', response.status);
    return { kind: 'unavailable' };
  }

  let body: unknown;

  try {
    body = await response.json();
  } catch (error) {
    console.error('Slink extension configuration was not JSON:', error);
    return { kind: 'unavailable' };
  }

  return parseExtensionInfo(body);
}

function parseExtensionInfo(value: unknown): ExtensionInfo {
  if (!isRecord(value) || value.schema_version !== 1) {
    return { kind: 'unavailable' };
  }

  const auth = value.auth;
  if (!isRecord(auth) || typeof auth.kind !== 'string') {
    return { kind: 'unavailable' };
  }

  if (auth.kind === 'unconfigured') return { kind: 'unconfigured' };
  if (auth.kind !== 'authx_oidc') return { kind: 'unavailable' };

  const { issuer, authorization_endpoint: authorizationEndpoint, client_id: clientId } = auth;
  const scopes = auth.scopes;

  if (
    typeof issuer !== 'string' ||
    !isSafeServiceUrl(issuer) ||
    typeof authorizationEndpoint !== 'string' ||
    !isSafeServiceUrl(authorizationEndpoint) ||
    typeof clientId !== 'string' ||
    clientId.length === 0 ||
    !Array.isArray(scopes) ||
    scopes.length === 0 ||
    !scopes.every((scope) => typeof scope === 'string' && scope.length > 0)
  ) {
    return { kind: 'unavailable' };
  }

  return {
    kind: 'authx_oidc',
    authx: {
      issuer,
      authorizationEndpoint,
      clientId,
      scopes,
    },
  };
}

// Authx is reached through a full-page browser flow, which needs no host
// permission. Still refuse non-HTTP schemes and plain HTTP outside localhost so
// a misconfigured service cannot point the flow at something unexpected.
function isSafeServiceUrl(value: string): boolean {
  try {
    const url = new URL(value);

    if (url.protocol === 'https:') return true;

    return (
      url.protocol === 'http:' &&
      ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)
    );
  } catch {
    return false;
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null;
}
