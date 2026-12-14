# The only Android file kept in the repo. GitHub Actions generates the rest.
# (The workflow also turns R8 shrinking off; these rules are a second safeguard.)

# ML Kit references optional language packs we don't include; without these
# lines the release APK build fails with "Missing class" errors.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# ML Kit finds its components by class name: renaming them breaks every read
# (NullPointerException "getClass() on a null object reference").
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_** { *; }
-keep class com.google_mlkit_** { *; }
-keep class * implements com.google.firebase.components.ComponentRegistrar { *; }
