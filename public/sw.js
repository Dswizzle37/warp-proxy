importScripts("/scram/scramjet.all.js");

const { ScramjetServiceWorker } = $scramjetLoadWorker();
const scramjet = new ScramjetServiceWorker();

self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (e) => e.waitUntil(self.clients.claim()));

// Links like roblox://, steam://, mailto: are meant to open a native app, not load a page.
// Scramjet can't proxy them, so show a friendly page instead of its error screen.
function appLinkTarget(event) {
  const prefix = scramjet.config?.prefix || "/scramjet/";
  const path = new URL(event.request.url).pathname;
  if (!path.startsWith(prefix)) return null;
  let target;
  try { target = decodeURIComponent(path.slice(prefix.length)); } catch { return null; }
  const m = /^([a-z][a-z0-9+.-]*):/i.exec(target);
  if (!m || /^(https?|blob|data|about|javascript)$/i.test(m[1])) return null;
  return { scheme: m[1].toLowerCase(), url: target };
}

const esc = (s) => s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

function appLinkPage({ scheme, url }) {
  const name = scheme === "roblox" || scheme.startsWith("roblox-") ? "Roblox" : scheme;
  const html = `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Opens in an app</title>
<style>body{font:16px system-ui,sans-serif;background:#0f1115;color:#e6e6e6;display:grid;place-items:center;min-height:100vh;margin:0}
main{max-width:520px;padding:24px}h1{font-size:22px}p{color:#b8bcc6;line-height:1.5}
a.btn{display:inline-block;margin-top:8px;padding:10px 16px;border-radius:8px;background:#3b82f6;color:#fff;text-decoration:none}</style>
<main><h1>This link opens the ${esc(name)} app</h1>
<p>The page tried to open <code>${esc(scheme)}://</code>, which launches an installed app instead of loading a website.
A web proxy can't run it inside the browser${name === "Roblox" ? ": Roblox games only run in the Roblox app" : ""}.</p>
<p>If the app is installed, you can try opening it directly. It connects on its own, not through this proxy.</p>
<a class="btn" href="${esc(url)}" target="_top">Try opening the app</a></main>`;
  return new Response(html, { headers: { "content-type": "text/html; charset=utf-8" } });
}

async function handleRequest(event) {
  await scramjet.loadConfig();
  if (scramjet.route(event)) {
    const app = appLinkTarget(event);
    if (app) return appLinkPage(app);
    return scramjet.fetch(event);
  }
  return fetch(event.request);
}

self.addEventListener("fetch", (event) => {
  event.respondWith(handleRequest(event));
});
