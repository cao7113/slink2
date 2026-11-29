export type Credentials = {
  token: string;
  keyId: string;
  email: string;
  expiresAt: string;
};

export function credentialsKey(origin: string): string {
  return `credentials:${origin}`;
}

export function isCredentials(value: unknown): value is Credentials {
  if (typeof value !== 'object' || value === null) return false;

  const credentials = value as Record<string, unknown>;

  return (
    typeof credentials.token === 'string' &&
    typeof credentials.keyId === 'string' &&
    typeof credentials.email === 'string' &&
    typeof credentials.expiresAt === 'string'
  );
}

export function isExpired(credentials: Credentials, now = Date.now()): boolean {
  const expiresAt = Date.parse(credentials.expiresAt);
  return Number.isNaN(expiresAt) || expiresAt <= now;
}
