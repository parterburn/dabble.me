// The daily reminder on Android (PushReminder). It does nothing else: pages load as they would
// without it. At the top of the site, not in /assets, because it only covers
// pages under its own address.

self.addEventListener("push", (event) => {
  const reminder = event.data?.json() ?? {};
  event.waitUntil(self.registration.showNotification(reminder.title || "How was your day?", {
    body: reminder.body,
    icon: "/android-chrome-192x192.png",
    // Drawn in one color in the status bar, from its shape alone.
    badge: "/notification-badge.png",
    // Yesterday's, still there unread, is replaced.
    tag: "daily-reminder",
    renotify: true,
    data: { url: reminder.url || "/today" },
  }));
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  event.waitUntil(self.clients.openWindow(event.notification.data.url));
});
