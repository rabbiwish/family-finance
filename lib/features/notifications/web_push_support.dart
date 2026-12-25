/// Whether this browser can show notifications.
enum WebPushSupport {
  /// Not running in a browser (Android app).
  notWeb,
  ready,

  /// iPhone/iPad in a browser tab: Apple allows notifications only for apps
  /// opened from the Home Screen.
  needsHomeScreen,
  unsupported,
}
