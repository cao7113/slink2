export type ConnectionStatus = 'connected' | 'offline' | 'unconfigured';

export type AccountState =
  | { status: 'signed_in'; email: string }
  | { status: 'signed_out' }
  | { status: 'offline'; email?: string };

import type { Environment } from './environments';

export type CollectError =
  | 'disabled'
  | 'signed_out'
  | 'forbidden'
  | 'unavailable'
  | 'invalid_url'
  | 'invalid_response'
  | 'link_unavailable'
  | 'failed';

export type LastCollectResult =
  | { status: 'idle' }
  | {
      status: 'success';
      created: boolean;
      alreadyCollected: boolean;
      at: string;
    }
  | { status: 'error'; reason: CollectError; at: string };

export type ExtensionSettings = {
  collectEnabled: boolean;
  collectFormEnabled: boolean;
};

export type AuthResult =
  | { ok: true; account: { status: 'signed_in'; email: string } }
  | { ok: false; error: 'unconfigured' | 'unavailable' | 'failed' };

export type ActionResult = { ok: true } | { ok: false; error: 'unavailable' | 'failed' };

export type EnvironmentResult = { environment: Environment } | { error: 'unavailable' };

export type SetEnvironmentResult =
  | { ok: true }
  | { ok: false; error: 'invalid' | 'failed' };

export type ShortcutResult = { shortcut: string | null };

export type ExtensionMessage =
  | { type: 'get-environment' }
  | { type: 'set-environment'; id: string }
  | { type: 'get-settings' }
  | { type: 'set-collect-enabled'; enabled: boolean }
  | { type: 'set-collect-form-enabled'; enabled: boolean }
  | { type: 'check-connection'; environmentId: string }
  | { type: 'get-account'; environmentId: string }
  | { type: 'connect-account'; environmentId: string }
  | { type: 'disconnect-account'; environmentId: string }
  | { type: 'get-collect-shortcut' }
  | { type: 'get-last-collect-result' };

export function isLastCollectResult(value: unknown): value is LastCollectResult {
  if (typeof value !== 'object' || value === null) return false;

  const result = value as Record<string, unknown>;

  switch (result.status) {
    case 'idle':
      return true;

    case 'success':
      return (
        typeof result.created === 'boolean' &&
        typeof result.alreadyCollected === 'boolean' &&
        typeof result.at === 'string'
      );

    case 'error':
      return typeof result.reason === 'string' && typeof result.at === 'string';

    default:
      return false;
  }
}

export function isExtensionMessage(value: unknown): value is ExtensionMessage {
  if (typeof value !== 'object' || value === null) return false;

  const message = value as Record<string, unknown>;

  switch (message.type) {
    case 'get-environment':
    case 'get-settings':
    case 'get-collect-shortcut':
    case 'get-last-collect-result':
      return true;

    case 'set-environment':
      return typeof message.id === 'string';

    case 'set-collect-enabled':
    case 'set-collect-form-enabled':
      return typeof message.enabled === 'boolean';

    case 'check-connection':
    case 'get-account':
    case 'connect-account':
    case 'disconnect-account':
      return typeof message.environmentId === 'string';

    default:
      return false;
  }
}
