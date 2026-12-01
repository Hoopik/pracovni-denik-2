from pathlib import Path
import json
import hashlib

root = Path("build/web")
index = root / "index.html"
html = index.read_text(encoding="utf-8")
html = html.replace("</body>", """<script>
if ('serviceWorker' in navigator) {
  window.addEventListener('load', () => {
    navigator.serviceWorker.register('./denik2-sw.js', {scope: './'}).catch(console.error);
  });
}
</script></body>""")
index.write_text(html, encoding="utf-8")
manifest = root / "manifest.json"
data = json.loads(manifest.read_text())
data.update(name="Pracovní deník 2.0", short_name="Deník 2.0", id="/pracovni-denik-2/", start_url="./", scope="./", display="standalone")
manifest.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
files = sorted(p for p in root.rglob("*") if p.is_file() and p.name not in {"denik2-sw.js","flutter_service_worker.js"} and not p.name.endswith(".map"))
version = hashlib.sha256(b"".join(hashlib.sha256(p.read_bytes()).digest() for p in files)).hexdigest()[:16]
urls = ["./"] + ["./" + p.relative_to(root).as_posix() for p in files]
worker = """
const CACHE = 'pracovni-denik-2-offline-VERSION';
const FILES = URLS;
self.addEventListener('install', event => {
  event.waitUntil(caches.open(CACHE).then(cache => cache.addAll(FILES)));
});
self.addEventListener('activate', event => {
  event.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(k => k.startsWith('pracovni-denik-2-offline-') && k !== CACHE).map(k => caches.delete(k)))).then(() => self.clients.claim()));
});
self.addEventListener('fetch', event => {
  const url = new URL(event.request.url);
  if (event.request.method !== 'GET' || url.origin !== self.location.origin || !url.pathname.startsWith(new URL(self.registration.scope).pathname)) return;
  event.respondWith(caches.open(CACHE).then(async cache => {
    if (event.request.mode === 'navigate') {
      return (await cache.match('./index.html')) || fetch(event.request);
    }
    const hit = await cache.match(event.request, {ignoreSearch:true});
    return hit || fetch(event.request);
  }));
});
"""
(root / "denik2-sw.js").write_text(worker.replace("VERSION", version).replace("URLS", json.dumps(urls)), encoding="utf-8")
