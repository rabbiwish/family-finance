/* Background push notification service worker for Family Finance Web / iOS PWA. */
importScripts('https://www.gstatic.com/firebasejs/10.14.1/firebase-app-compat.js');
importScripts('https://www.gstatic.com/firebasejs/10.14.1/firebase-messaging-compat.js');

firebase.initializeApp({
  apiKey: 'AIzaSyBNyIKN72bmUq3vIDtCHFMFIAaulEe7a1w',
  authDomain: 'family-finance-app-bd.firebaseapp.com',
  projectId: 'family-finance-app-bd',
  storageBucket: 'family-finance-app-bd.firebasestorage.app',
  messagingSenderId: '1041244450810',
  appId: '1:1041244450810:web:c40815228c030db8ae3e43',
});

const messaging = firebase.messaging();

messaging.onBackgroundMessage((payload) => {
  const title =
    (payload.notification && payload.notification.title) ||
    (payload.data && payload.data.title) ||
    'Family Finance';
  const body =
    (payload.notification && payload.notification.body) ||
    (payload.data && payload.data.body) ||
    '';

  return self.registration.showNotification(title, {
    body,
    icon: '/family-finance/icons/Icon-192.png',
    badge: '/family-finance/icons/Icon-192.png',
    data: payload.data || {},
  });
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  event.waitUntil(
    clients.matchAll({ type: 'window', includeUncontrolled: true }).then((list) => {
      for (const client of list) {
        if ('focus' in client) {
          return client.focus();
        }
      }
      if (clients.openWindow) {
        return clients.openWindow('/family-finance/#/notifications');
      }
      return undefined;
    })
  );
});
