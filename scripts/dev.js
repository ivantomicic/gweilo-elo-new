#!/usr/bin/env node

const { spawn, spawnSync } = require("node:child_process");
const fs = require("node:fs");
const http = require("node:http");
const os = require("node:os");
const path = require("node:path");
const { setTimeout: delay } = require("node:timers/promises");

const root = path.resolve(__dirname, "..");
const portless = path.join(root, "node_modules/portless/dist/cli.js");
const origin = "http://gweilo.local";
const mode = ["--no-tls", "--port", "80", "--lan"];

function nodeRuntime() {
  const candidates = process.env.GWEILO_NODE_BINARY
    ? [process.env.GWEILO_NODE_BINARY]
    : [
        process.execPath,
        "/opt/homebrew/opt/node@24/bin/node",
        "/opt/homebrew/bin/node",
        "/usr/local/opt/node@24/bin/node",
        // Codex's bundled runtime is useful when the terminal still uses Node 20.
        path.join(os.homedir(), ".cache/codex-runtimes/codex-primary-runtime/dependencies/node/bin/node"),
      ];
  for (const candidate of candidates) {
    if (!fs.existsSync(candidate)) continue;
    const version = spawnSync(candidate, ["-p", "process.versions.node"], { encoding: "utf8" });
    if (version.status === 0 && Number(version.stdout.trim().split(".")[0]) >= 24) return candidate;
  }
  throw new Error("Local domains need Node 24+. Run nvm use, or set GWEILO_NODE_BINARY to a Node 24+ executable.");
}

function proxyEnvironment(node) {
  return {
    ...process.env,
    PATH: [path.dirname(node), path.join(root, "node_modules/.bin"), process.env.PATH].filter(Boolean).join(path.delimiter),
    PORTLESS: "1",
    PORTLESS_LAN: "1",
    PORTLESS_TLD: "local",
    PORTLESS_HTTPS: "0",
    PORTLESS_PORT: "80",
    PORTLESS_WILDCARD: "0",
  };
}

function proxyResponds(port = 80) {
  return new Promise((resolve) => {
    const request = http.request({ hostname: "127.0.0.1", port, method: "HEAD", timeout: 500 }, (response) => {
      response.resume();
      resolve(response.headers["x-portless"] === "1");
    });
    request.on("error", () => resolve(false));
    request.on("timeout", () => { request.destroy(); resolve(false); });
    request.end();
  });
}

async function waitForProxy() {
  const deadline = Date.now() + 10000;
  do {
    if (await proxyResponds()) return;
    await delay(100);
  } while (Date.now() < deadline);
  throw new Error("Portless is not responding on port 80. Check ~/.portless/service.log and run npm run setup:local.");
}

function stageRuntime(runtimeRoot = path.join(os.homedir(), "Library/Application Support/Local App Proxy")) {
  const source = path.dirname(path.dirname(portless));
  const { name, version } = JSON.parse(fs.readFileSync(path.join(source, "package.json"), "utf8"));
  if (name !== "portless" || version !== "0.15.8") throw new Error("Run npm install to restore Portless 0.15.8.");
  const target = path.join(runtimeRoot, `portless-${version}`);
  const cli = path.join(target, "dist/cli.js");
  if (!fs.existsSync(cli)) {
    fs.mkdirSync(runtimeRoot, { recursive: true });
    const temporary = fs.mkdtempSync(path.join(runtimeRoot, ".install-"));
    try {
      fs.cpSync(source, temporary, { recursive: true, dereference: true });
      try { fs.renameSync(temporary, target); }
      catch (error) {
        if (!["EEXIST", "ENOTEMPTY"].includes(error.code) || !fs.existsSync(cli)) throw error;
      }
    } finally { fs.rmSync(temporary, { recursive: true, force: true }); }
  }
  return cli;
}

function validateProxy(node, env) {
  // The caller checks readiness first, so this only validates the running proxy.
  // Never restart another project's shared service or replace a port-80 listener.
  const result = spawnSync(node, [portless, "proxy", "start", ...mode], { cwd: root, env, encoding: "utf8", timeout: 10000 });
  if (result.error || result.status !== 0) {
    if (result.stdout) process.stderr.write(result.stdout);
    if (result.stderr) process.stderr.write(result.stderr);
    const error = result.error || new Error("Shared proxy configuration differs. Run npm run setup:local to configure LAN HTTP mode.");
    error.configMismatch = !result.error && `${result.stdout}${result.stderr}`.includes("Proxy is already running on port 80 with a different config.");
    throw error;
  }
}

function runChild(node, args, env) {
  const child = spawn(node, args, { cwd: root, env, stdio: "inherit" });
  const handlers = new Map();
  for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"]) {
    const handler = () => child.kill(signal);
    handlers.set(signal, handler);
    process.on(signal, handler);
  }
  return new Promise((resolve, reject) => {
    const cleanup = () => {
      for (const [signal, handler] of handlers) process.removeListener(signal, handler);
    };
    child.once("error", (error) => { cleanup(); reject(error); });
    child.once("exit", (code, signal) => {
      cleanup();
      process.exitCode = code ?? (128 + (os.constants.signals[signal] || 1));
      resolve(code);
    });
  });
}

async function main() {
  const args = process.argv.slice(2);
  if (args.length > 1 || (args.length === 1 && args[0] !== "--setup")) {
    throw new Error("Use npm run dev or npm run setup:local.");
  }
  const node = nodeRuntime();
  const env = proxyEnvironment(node);
  if (!fs.existsSync(portless)) throw new Error("Portless is missing. Run npm install first.");
  if (args[0] === "--setup") {
    if (process.platform !== "darwin") throw new Error("This service setup targets macOS.");
    if (await proxyResponds()) {
      try {
        validateProxy(node, env);
        console.log("Shared Portless LAN HTTP proxy is ready; reusing the existing service.");
        return;
      } catch (error) {
        if (!error.configMismatch) throw error;
        console.log("Reconfiguring the shared Portless service for LAN HTTP on port 80.");
      }
    }
    console.log("Installing the shared local proxy. macOS may ask for an administrator password.");
    const code = await runChild(node, [stageRuntime(), "service", "install", ...mode], env);
    if (code !== 0) return;
    await waitForProxy();
    console.log("Shared proxy ready. Run npm run dev, then open " + origin);
    return;
  }
  if (!await proxyResponds()) {
    throw new Error("The shared Portless proxy is unavailable. Run npm run setup:local in a terminal. If port 80 is occupied, inspect it with lsof -nP -iTCP:80 -sTCP:LISTEN.");
  }
  validateProxy(node, env);
  console.log(`\nGweilo: ${origin} (Mac and phone on the same network)\n`);
  // Portless assigns PORT, publishes Bonjour, forwards HMR, and owns child cleanup.
  await runChild(node, [portless, "gweilo", node, path.join(root, "node_modules/next/dist/bin/next"), "dev", "--hostname", "127.0.0.1"], {
    ...env,
    NEXT_PUBLIC_SITE_URL: origin,
  });
}

module.exports = { proxyResponds, proxyEnvironment, stageRuntime };
if (require.main === module) main().catch((error) => { console.error(error.message); process.exitCode = 1; });
