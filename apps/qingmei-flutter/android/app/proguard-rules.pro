# Preserve media_kit & libmpv Android JNI helper classes during R8 shrinking.
-keep class com.alexmercerind.media_kit_video.** { *; }
-keep class com.alexmercerind.media_kit_libs_android_video.** { *; }
-keep class com.alexmercerind.mediakitandroidhelper.** { *; }
-keepclassmembers class io.flutter.embedding.engine.FlutterEngine {
    private io.flutter.embedding.engine.FlutterJNI flutterJNI;
}
