# OCR Daily

Take a photo, read the numbers in it, and add or subtract them.
Nothing is built on the laptop: GitHub Actions builds the Android APK and the Windows EXE.

## Files

| File | What it is |
|---|---|
| `lib/main.dart` | The screen: Camera/Gallery buttons, text box, number list, total |
| `lib/calc.dart` | The logic: find numbers in text, add/subtract them |
| `lib/ocr_service.dart` | OCR (Google ML Kit, Android/iOS only) |
| `test/calc_test.dart` | Checks for the logic; run on GitHub before each build |
| `pubspec.yaml` | App name and packages used |
| `.github/workflows/build.yml` | The GitHub Actions build |
| `android/app/proguard-rules.pro` | Small fix the Android release build needs |

## Get the app

1. Push to the `main` branch on GitHub.
2. Open the repo's **Actions** tab and wait 5–10 minutes for the run to finish (green tick).
3. Open the run and scroll down to **Artifacts**:
   - `ocr-daily-android-apk`: unzip it and install the `.apk` on your phone (allow "install unknown apps" once).
   - `ocr-daily-windows`: unzip it and run `ocr_daily.exe`. Keep it next to the other files in that folder.

On Windows there's no OCR yet. Type or paste text and the numbers are added up the same way.

## If a build fails

Open the failed run in the Actions tab, click the red step, and copy the error.
