# Flutter embedding & native app entry point
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class com.wweiyi.mubangumi.** { *; }

# Keep Android AppWidget & home_widget bridge
-keep class es.antonborri.home_widget.** { *; }
-keep class * extends android.appwidget.AppWidgetProvider { *; }

# Keep Shorebird updater & sqflite & local notifications
-keep class dev.shorebird.** { *; }
-keep class com.tekartik.sqflite.** { *; }
-keep class com.dexterous.flutterlocalnotifications.** { *; }

# Keep JavascriptInterface bridges used by webview_flutter
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# Keep mobile_scanner / MLKit / CameraX JNI & reflection classes
-keep class dev.steenbakker.mobile_scanner.** { *; }
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.libraries.barhopper.** { *; }
-keep class androidx.camera.** { *; }

# Keep flutter_secure_storage / Tink / AndroidX crypto
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class com.google.crypto.tink.** { *; }
-keep class androidx.security.crypto.** { *; }

# Keep file_picker / open_filex / share_plus / image_picker plugins
-keep class com.mr.flutter.plugin.filepicker.** { *; }
-keep class com.crazecoder.openfile.** { *; }
-keep class dev.fluttercommunity.plus.** { *; }

# Silence harmless optional compile-time annotations from transitive deps
-dontwarn javax.annotation.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn org.codehaus.mojo.animal_sniffer.**
-dontwarn com.google.android.play.core.**
