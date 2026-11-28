# Local development on Mac and phone

```sh
nvm use                 # Node 24+; .nvmrc selects 24
npm install
npm run setup:local     # Once per Mac; reuses the existing shared proxy
npm run dev
```

Open **http://gweilo.local** on the Mac or a phone on the same network. The Mac
must stay awake. Bonjour/mDNS discovers the Mac; no router DNS changes are needed.
Gweilo's admin screens live under the same origin at `/admin`.

The launcher also finds Node 24+ in common Homebrew locations or the Codex bundled
runtime if the shell still uses an older Node. Set `GWEILO_NODE_BINARY` to an
absolute executable path to override that selection. Prefer Node 24+ for npm
installation too, since Portless requires it.

`npm run dev` uses the pinned Portless 0.15.8 package and explicitly selects LAN,
`.local`, HTTP, and proxy port 80. Next.js listens on loopback at an automatically
assigned internal port. `NEXT_PUBLIC_SITE_URL` is set to `http://gweilo.local` for
this development process, overriding a production value in `.env.local`.
Production URLs continue to come from the deployment environment.

The shared proxy is a persistent macOS service. It can serve Pebble Mafia and
Gweilo together. Setup reuses a compatible running proxy. On a fresh Mac, it stages
the complete pinned package under
`~/Library/Application Support/Local App Proxy/portless-0.15.8/` before installing
the service. Keep that folder and its Node executable in place. Installation may
ask for an administrator password; the app runs as your normal user.

Stopping `npm run dev` with Ctrl+C removes Gweilo's route and stops its Next.js
process, leaving the shared proxy and other applications running. Do not run npm
with sudo or uninstall the shared service to stop one app. Another running
checkout needs a different Portless app name; the default name `gweilo` is shared
by all checkouts.

## Login

Gweilo already builds its Google login return URL from the browser's current
origin. In the connected Supabase project's **Authentication → URL Configuration →
Redirect URLs**, include `http://gweilo.local/**`. Preserve the production and
native return URLs and the production Site URL. Google's provider callback stays
the hosted Supabase `/auth/v1/callback` URL.

Sessions are separate for every origin and device, so sign in again on the new
hostname. The hostname uses the backend selected by `.env.local`; it does not
create a separate database.

## Verification and troubleshooting

```sh
curl --noproxy '*' -I http://gweilo.local
lsof -nP -iTCP:80 -sTCP:LISTEN
```

Check that the Mac and phone load the app, component edits update through hot
reload, and login returns to `gweilo.local`. The phone must share a network with
the Mac; guest Wi-Fi isolation, firewalls, VPNs, or blocked multicast can prevent
access. HTTP features requiring a secure context need a separately configured
trusted HTTPS setup or tunnel.

If startup says the proxy is unavailable, inspect `~/.portless/service.log` and
run `npm run setup:local`. Setup waits for an `x-portless: 1` response on port 80
after installation. An unrelated port-80 listener is never terminated. A
recognized Portless configuration mismatch can be repaired by setup; coordinate
with other projects because this changes the shared service settings.

This replaces the old `gweilo.test` route managed by Local's nginx router. The
launcher no longer writes or reloads Local's configuration. If Local is running
and occupies port 80, stop its router through Local before installing Portless.

Reference: [Portless](https://github.com/vercel-labs/portless).
