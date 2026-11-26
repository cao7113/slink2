export type Environment = {
  id: string;
  label: string;
  apiBaseUrl: string;
  authxIssuer: string;
  oidcClientId: string | null;
};

export const developmentEnvironment: Environment = {
  id: 'development',
  label: '本地开发',
  apiBaseUrl: 'http://localhost:4004',
  authxIssuer: 'http://localhost:4000',
  oidcClientId: '00000000-0000-7000-8000-000000000006',
};

// TODO: register a production Authx client and add the production environment
// before shipping to the Chrome Web Store.
export const localProductionEnvironment: Environment = {
  id: 'local-production',
  label: '本地生产',
  apiBaseUrl: 'https://slink2.s',
  authxIssuer: 'https://authx.s',
  oidcClientId: null,
};

export const environments: Environment[] = import.meta.env.DEV
  ? [developmentEnvironment, localProductionEnvironment]
  : [localProductionEnvironment];

export const defaultEnvironment: Environment =
  environments[0] ?? localProductionEnvironment;

export function findEnvironment(id: string | null | undefined): Environment | undefined {
  return environments.find((environment) => environment.id === id);
}
