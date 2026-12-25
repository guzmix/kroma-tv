# KromaTV replaces FlutterActivity's FlutterView with TvFlutterView at runtime so
# Android TV / Google TV accepts Flutter as a text editor (onCheckIsTextEditor).
# MainActivity also observes TextInputChannel through reflection. Keep these
# embedding member names intact when R8 obfuscates release builds.
-keepclassmembers class io.flutter.embedding.android.FlutterActivity {
    io.flutter.embedding.android.FlutterActivityAndFragmentDelegate delegate;
}

-keepclassmembers class io.flutter.embedding.android.FlutterActivityAndFragmentDelegate {
    io.flutter.embedding.android.FlutterView flutterView;
    io.flutter.embedding.engine.renderer.FlutterUiDisplayListener flutterUiDisplayListener;
    android.view.ViewTreeObserver$OnPreDrawListener activePreDrawListener;
    void delayFirstAndroidViewDraw(io.flutter.embedding.android.FlutterView);
}

-keepclassmembers class io.flutter.embedding.engine.systemchannels.TextInputChannel {
    io.flutter.embedding.engine.systemchannels.TextInputChannel$TextInputMethodHandler textInputMethodHandler;
}

# Referenced by string name in AndroidManifest.xml meta-data for Google Cast.
-keep class com.kromatv.kroma_tv.CastOptionsProvider { *; }
