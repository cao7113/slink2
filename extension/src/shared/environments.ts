export type Environment = {
  id: string;
  label: string;
  origin: string;
};

// An environment only describes the Slink2 service. Authx issuer, public
// client id and authorization endpoint are returned by that service through
// GET /api/extension/info, so a re-registered client or a different Authx
// instance never requires rebuilding the extension.

export const developmentEnvironment: Environment = {
  id: 'development',
  label: '本地开发',
  origin: 'http://localhost:4004',
};

export const localProductionEnvironment: Environment = {
  id: 'local-production',
  label: '本地生产',
  origin: 'https://slink2.s',
};

export const productionEnvironment: Environment = {
  id: 'production',
  label: '正式环境',
  origin: 'https://slink2.fly.dev',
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
