import { defineConfig } from 'wxt';
import {
  developmentEnvironments,
  productionEnvironments,
} from './src/shared/environments';

const args = process.argv.slice(2);
const modeIndex = args.findIndex((arg) => arg === '--mode' || arg === '-m');
const explicitMode =
  modeIndex >= 0
    ? args[modeIndex + 1]
    : args.find((arg) => arg.startsWith('--mode='))?.slice('--mode='.length);
const mode =
  explicitMode ??
  (args.some((arg) => arg === 'build' || arg === 'zip') ? 'production' : 'development');

// Only development builds load unpacked into a local browser. Store builds omit
// the key and are the only ones that should reach end users.
const unpacked = process.env.WXT_UNPACKED === '1' || mode === 'development';

const environments = mode === 'development' ? developmentEnvironments : productionEnvironments;

// Page opened when the dev browser starts. Override with:
//   WXT_START_URL=http://localhost:4004/some/page bun run dev
const startUrl =
  process.env.WXT_START_URL || environments[0]?.origin || 'http://localhost:4004';

// Chrome derives the extension id from this public key, keeping
// chrome.identity.getRedirectURL() stable for unpacked loads (development and
// local production). Store builds omit it.
const UNPACKED_EXTENSION_KEY =
  'MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAtvGo5opIM0o8/g1uJgNvNGA2H/Bf3oEmBhdBKGC7kMr8Y3WoHct4a+MlM6QfPXftZfUqHsxe7PAsLkQfpOqdOWge1hAjh9bsveXva3BKyOaJy/7PrJTVQFuWQhoKm7N6dR0HpzY0Hw8fyMeLEGyeUziw5ekDvkh9T554Xmd3ztB7f601buLAAKXGI3oH8BEtwjG1XWNheYckqV08G+Dpkpd8T9VVxN7lGOGBnT/R5Cx4h3uv4MF4mqXxVGW/K4tibNZ95lrv6+ZsDStaTAvjsMZWwTpwp6Istb8Gei/n2Wo9vCrdCWarIS2+xgPHsgiXF65KJRqscTNgESLcPhVxEQIDAQAB';

const extensionIcons = {
  16: '/icon/16.png',
  32: '/icon/32.png',
  48: '/icon/48.png',
  96: '/icon/96.png',
  128: '/icon/128.png',
};

// See https://wxt.dev/api/reference/wxt/interfaces/inlineconfig.html
export default defineConfig({
  srcDir: 'src',
  modules: ['@wxt-dev/module-svelte'],
  webExt: {
    startUrls: [startUrl],
  },
  manifest: {
    name: 'Slink Collector',
    description: '收藏当前网页到 Slink',
    icons: extensionIcons,
    action: {
      default_icon: extensionIcons,
    },
    permissions: ['storage', 'identity', 'tabs'],
    // Only Slink2 origins: provider configuration comes from
    // GET /api/extension/info, and launchWebAuthFlow needs no Authx host
    // permission.
    host_permissions: [
      ...new Set(environments.map(({ origin }) => `${origin}/*`)),
    ],
    commands: {
      'collect-link': {
        suggested_key: {
          default: 'Alt+Shift+S',
          mac: 'Command+E',
        },
        description: '收藏当前网页',
      },
    },
    ...(unpacked ? { key: UNPACKED_EXTENSION_KEY } : {}),
    browser_specific_settings: {
      gecko: { id: 'slink-collector@slink.local' },
    },
  },
});
