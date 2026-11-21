Source: pub.dev webview_flutter_windows 1.1.1, unchanged upstream version.
Original archive SHA-256: 889c9874aee8abf6a4c15c9885d38827e229d29c22a1bd7a645c10392f8a676f
License: LICENSE (BSD-3-Clause).

Local change: setAllowedNavigationOrigins installs synchronous WebView2
NavigationStarting, FrameNavigationStarting and document WebResourceRequested
handlers before any cookies or page loads. Direct loads are checked too. Denied
document requests receive a local 403, including redirected/frame requests.
The URL event reports blocked top-level attempts so the
application can hand them to an external browser. Frames are cancelled silently.
Configuration failure prevents the application from seeding cookies or loading.
The application supplies exact HTTPS origins; this does not filter subresources.

This is a native plugin change and requires a full package, not a Dart-only patch.
