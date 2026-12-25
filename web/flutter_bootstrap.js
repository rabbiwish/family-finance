{{flutter_js}}
{{flutter_build_config}}

// No serviceWorkerSettings on purpose: with them Flutter installs its own
// self-removing worker over firebase-messaging-sw.js, which drops this
// device's push registration and loads the page twice on every visit.
_flutter.loader.load();
