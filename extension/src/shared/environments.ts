export type Environment = {
  id: string;
  label: string;
  origin: string;
  authxIssuer: string | null;
  oidcClientId: string | null;
};

// Authx OIDC configuration per service environment. `null` means the
// environment has not been pointed at an Authx issuer yet; the extension will
// refuse to start a login instead of silently using another environment.
const unconfiguredAuthx = {
  authxIssuer: null,
  oidcClientId: null,
} as const;

// Local production registers its Authx client at deploy time and injects the
// generated id at build time:
//   WXT_LOCAL_PRODUCTION_OIDC_CLIENT_ID=... bun run build
const localProductionOidcClientId =
  (import.meta.env.WXT_LOCAL_PRODUCTION_OIDC_CLIENT_ID as string | undefined) || null;

export const developmentEnvironment: Environment = {
  id: 'development',
  label: '本地开发',
  origin: 'http://localhost:4004',
  authxIssuer: 'http://localhost:4000',
  oidcClientId: '00000000-0000-7000-8000-000000000006',
};

export const productionEnvironment: Environment = {
  id: 'production',
  label: '正式环境',
  origin: 'https://slink2.fly.dev',
  // TODO: register a production Authx client and add it here before enabling
  // login for the production environment.
  ...unconfiguredAuthx,
};

export const localProductionEnvironment: Environment = {
  id: 'local-production',
  label: '本地生产',
  origin: 'https://slink2.s',
  authxIssuer: 'https://authx.s',
  oidcClientId: localProductionOidcClientId,
};

// Production builds only expose environments that are safe to ship, so a stray
// `WXT_UNPACKED=1` build never lets end users point the extension at a local
// service.
export const productionEnvironments: Environment[] = [
  localProductionEnvironment,
  productionEnvironment,
];

export const defaultProductionEnvironment = productionEnvironment;

// Development builds additionally offer the local environment, and default to
// whichever tier the build is for.
export const developmentEnvironments: Environment[] = [
  developmentEnvironment,
  ...productionEnvironments,
];

export const environments: Environment[] = import.meta.env.DEV
  ? developmentEnvironments
  : productionEnvironments;

export const defaultEnvironment: Environment =
  environments[0] ?? defaultProductionEnvironment;

export function findEnvironment(id: string | null | undefined): Environment | undefined {
  return environments.find((environment) => environment.id === id);
}
