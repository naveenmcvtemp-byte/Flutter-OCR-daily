# The only Android file kept in the repo. GitHub Actions generates the rest.
# ML Kit references optional language packs we don't include; without these
# lines the release APK build fails with "Missing class" errors.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
