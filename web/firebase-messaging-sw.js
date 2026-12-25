/* Push worker for the Family Finance web app (iPhone Home Screen and browsers).
 *
 * It does not load the Firebase scripts: they show a notification by
 * themselves, which gave two for every push. Each push must show exactly one,
 * because iPhone stops delivering to apps that receive a push and show nothing.
 */
const APP_URL = self.registration.scope;
const PENDING_CACHE = 'ff-push';
const PENDING_KEY = APP_URL + '__open_route';

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));

function readPayload(event) {
  try {
    return (event.data && event.data.json()) || {};
  } catch (_) {
    return {};
  }
}

function appWindows() {
  return self.clients.matchAll({ type: 'window', includeUncontrolled: true });
}

self.addEventListener('push', (event) => {
  const payload = readPayload(event);
  const note = payload.notification || {};
  const data = payload.data || {};
  event.waitUntil(
    Promise.all([
      self.registration.showNotification(note.title || data.title || 'Family Finance', {
        body: note.body || data.body || '',
        icon: APP_URL + 'icons/Icon-192.png',
        badge: APP_URL + 'icons/Icon-192.png',
        tag: data.notification_id || undefined,
        data: { route: data.action_route || '/notifications' },
      }),
      // An open app refreshes its bell and confirms a test notification.
      appWindows().then((list) =>
        list.forEach((w) =>
          w.postMessage({ type: 'ff-push', category: data.category || '' })
        )
      ),
    ])
  );
});

// The page reads the route from the cache, so it is not lost when iPhone has
// put the app to sleep or it has to start from nothing.
async function openApp(route) {
  try {
    const cache = await caches.open(PENDING_CACHE);
    await cache.put(PENDING_KEY, new Response(JSON.stringify({ route, at: Date.now() })));
  } catch (_) {
    /* The app still opens, on Home. */
  }
  const list = await appWindows();
  if (list.length > 0) {
    list[0].postMessage({ type: 'ff-open' });
    try {
      await list[0].focus();
      return;
    } catch (_) {
      /* Fall through and open a window. */
    }
  }
  await self.clients.openWindow(APP_URL);
}

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const data = event.notification.data || {};
  event.waitUntil(openApp(data.route || '/notifications'));
});
