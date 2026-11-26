import { defineConfig } from 'wxt';

// Chrome derives the extension id from this public key, keeping
// browser.identity.getRedirectURL() stable for unpacked loads (development and
// local production). Store builds omit it.
const UNPACKED_EXTENSION_KEY =
  'MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAtvGo5opIM0o8/g1uJgNvNGA2H/Bf3oEmBhdBKGC7kMr8Y3WoHct4a+MlM6QfPXftZfUqHsxe7PAsLkQfpOqdOWge1hAjh9bsveXva3BKyOaJy/7PrJTVQFuWQhoKm7N6dR0HpzY0Hw8fyMeLEGyeUziw5ekDvkh9T554Xmd3ztB7f601buLAAKXGI3oH8BEtwjG1XWNheYckqV08G+Dpkpd8T9VVxN7lGOGBnT/R5Cx4h3uv4MF4mqXxVGW/K4tibNZ95lrv6+ZsDStaTAvjsMZWwTpwp6Istb8Gei/n2Wo9vCrdCWarIS2+xgPHsgiXF65KJRqscTNgESLcPhVxEQIDAQAB';

const building = process.argv.some((arg) => arg === 'build' || arg === 'zip');
const unpacked = process.env.WXT_UNPACKED === '1' || !building;

// See https://wxt.dev/api/reference/wxt/interfaces/inlineconfig.html
export default defineConfig({
  srcDir: 'src',
  modules: ['@wxt-dev/module-svelte'],
  manifest: {
    name: 'Slink Collector',
    description: '收藏当前网页到 Slink',
    permissions: ['storage', 'identity', 'tabs'],
    host_permissions: [
      'http://localhost:4004/*',
      'http://localhost:4000/*',
      'https://slink2.s/*',
      'https://authx.s/*',
    ],
    commands: {
      'collect-link': {
        suggested_key: { default: 'Alt+Shift+S' },
        description: '收藏当前网页',
      },
    },
    ...(unpacked ? { key: UNPACKED_EXTENSION_KEY } : {}),
    browser_specific_settings: {
      gecko: { id: 'slink-collector@slink.local' },
    },
  },
});
