const CACHE_NAME = 'kouji-kantan-pwa-v286-test-storage';
const CORE = ['./','./index.html','./field-register.html','./invoice.html','./shared-setup.html','./set-password.html','./test-storage-isolation.js','./shared-auth.js','./shared-auth-v2.js','./shared-auth-v3.js','./manifest.webmanifest','./icon.svg'];
self.addEventListener('install', event => event.waitUntil(caches.open(CACHE_NAME).then(cache => cache.addAll(CORE)).then(() => self.skipWaiting())));
self.addEventListener('activate', event => event.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(k => k.startsWith('kouji-kantan-pwa-') && k !== CACHE_NAME).map(k => caches.delete(k)))).then(() => self.clients.claim())));
self.addEventListener('fetch', event => {
 if (event.request.method !== 'GET') return;
 const requestUrl = new URL(event.request.url);
 // Supabase GET requests are always sent to the network with HTTP cache disabled.
 // They are never written to Cache Storage or served from an offline cache.
 if (requestUrl.origin === 'https://qprwvdizoforkcccpvzz.supabase.co') {
  event.respondWith(fetch(event.request, {cache:'no-store'}));
  return;
 }
 // Other cross-origin resources are left to the browser's normal fetch handling.
 if (requestUrl.origin !== self.location.origin) return;
 event.respondWith((async () => {
  const cache = await caches.open(CACHE_NAME);
  try {
   const response = await fetch(event.request, {cache:'no-store'});
   if (response.ok) {
    try { await cache.put(event.request, response.clone()); } catch (_) {}
   }
   return response;
  } catch (error) {
   const cached = await cache.match(event.request);
   if (cached) return cached;
   if (event.request.mode === 'navigate') {
    return (await cache.match(requestUrl.pathname)) || (await cache.match('./index.html')) || Response.error();
   }
   return Response.error();
  }
 })());
});
