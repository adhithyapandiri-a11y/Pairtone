// Replace the old, narrower /test/ worker with the shared root registration.
self.addEventListener('install',event=>event.waitUntil(self.skipWaiting()));
self.addEventListener('activate',event=>event.waitUntil((async()=>{
  for(const name of await caches.keys())if(name.startsWith('pt-preview-shell-'))await caches.delete(name);
  await self.registration.unregister();
})()));
