# CLAUDE.md: Flutter app, built in the cloud

This file sets how Claude works on this project. It can be copied unchanged into a
new Flutter project: the rules are general. Only the "This project" section at the end
is specific to this project; replace it in a new one.

## 1. The setup rule: nothing heavy on the laptop

- The laptop has only **Git** and **VS Code**. There is **no Flutter SDK, no Android SDK/Studio,
  no Visual Studio C++**. Don't ask the user to install them, and don't run `flutter` or `dart` locally.
- **GitHub Actions builds everything**: the Android APK, the Windows EXE, plus `flutter analyze`
  and `flutter test`. A push to `main` is how code gets compiled and tested.
- The user tests the APK on a real Android phone (downloaded from the run's Artifacts), not an emulator.
- A 5–10 minute build per change is accepted.

## 2. Repository layout

```
lib/                     Dart code (see section 3)
test/                    unit tests for the pure-logic files
pubspec.yaml             packages (latest versions, see section 4)
.github/workflows/build.yml
.github/scripts/run_and_report.sh
.gitattributes           *.sh text eol=lf
android/app/proguard-rules.pro   ONLY if a plugin needs R8 rules (e.g. ML Kit)
README.md                plain-language: what it does, files table, how to get the app
```

- **Don't commit `android/`, `windows/` or `ios/` platform folders.** CI generates them with
  `flutter create --platforms=... .` (this keeps existing files, e.g. `proguard-rules.pro`).
  Platform tweaks (minSdk, app label, manifest lines) are made with `sed` in the workflow
  right after `flutter create`.
- Don't commit user photos, sample data or generated outputs unless the user asks.

## 3. Code architecture

- **Pure logic in its own files** (no Flutter widgets; only `dart:ui` types like `Rect` if needed),
  e.g. parsing and math. Every logic file gets tests in `test/`. CI runs them before building,
  so they stand in for a local compiler.
- **Services** wrap plugins (camera, OCR, storage) in one small file each, behind simple functions or classes.
- **Pages** (screens) are one file each and hold UI only.
- **Painters** (`CustomPainter` / plain functions on `Canvas`) when drawing overlays; the same code
  draws on screen and into saved images.
- **Platform differences**: check with `defaultTargetPlatform` / `kIsWeb` (not `dart:io Platform`).
  If a feature can't work on a platform (e.g. ML Kit on Windows), show a simpler fallback
  screen there instead of failing the build.
- **Money/decimal math is exact**: use BigInt-scaled decimals, never `double` sums.
- Lock to portrait when a camera overlay must line up with the preview.

## 4. Writing code without a local compiler

Every mistake costs a 10-minute round trip, so check before pushing:

1. **Use current package versions.** Look them up, don't guess from memory:
   `curl -s https://pub.dev/api/packages/<name>` gives `latest.version` and the SDK/Flutter constraints.
   Set `environment:` in pubspec to match the newest constraint.
2. **Check the real API** of any package whose API you're unsure of: download its source into the
   scratchpad (`https://pub.dev/api/packages/<name>/versions/<v>/archive.tar.gz`) and grep constructors,
   method names and exports. Also read the plugin's `android/build.gradle` (minSdk) and
   `AndroidManifest.xml` (permissions).
3. **Trace every test by hand** against the code before pushing.
4. Prefer explicit code over subtle language rules (e.g. use `final x = y!;` and then `x`,
   rather than relying on null promotion after `y!`).

## 5. The build (GitHub Actions)

Jobs: `test` (pub get → analyze → test) → then `android` and `windows` in parallel.
Every important step runs through `run_and_report.sh`, so a failure's error text is posted as an
**annotation**. Annotations can be read through the public API without signing in; full logs can't.

### Watching a build and reading errors (public repo, no `gh`, no login)

```bash
R=https://api.github.com/repos/<owner>/<repo>
curl -s "$R/actions/runs?per_page=1"                 # id, status, conclusion, head_sha
curl -s "$R/actions/runs/<run_id>/jobs"              # which job/step failed + job ids
curl -s "$R/check-runs/<job_id>/annotations"         # the error text from run_and_report.sh
```
Wait for a run with a background loop (poll every **90 s** until `completed`), not foreground sleeps.
Without a token GitHub allows only **60 API calls per hour** per IP; polling faster locks you out for up to an hour.
If a build fails, read the annotation, fix it, push again, then tell the user what was wrong.

### `.github/workflows/build.yml` (template: change `ocr_daily` / `com.ocrdaily`)

```yaml
name: Build

on:
  push:
    branches: [main]
  pull_request:
  workflow_dispatch:

defaults:
  run:
    shell: bash

jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          cache: true
      - run: flutter --version
      - run: bash .github/scripts/run_and_report.sh flutter pub get
      - run: bash .github/scripts/run_and_report.sh flutter analyze --no-fatal-infos --no-fatal-warnings
      - run: bash .github/scripts/run_and_report.sh flutter test

  android:
    needs: test
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5
      - uses: actions/setup-java@v5
        with:
          distribution: temurin
          java-version: "17"
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          cache: true
      - name: Generate Android project files
        run: |
          flutter create --platforms=android --project-name ocr_daily --org com.ocrdaily .
          sed -i -E 's/minSdk = flutter\.minSdkVersion/minSdk = maxOf(flutter.minSdkVersion, 24)/' android/app/build.gradle.kts || true
          sed -i 's/android:label="ocr_daily"/android:label="OCR Daily"/' android/app/src/main/AndroidManifest.xml || true
          # Android lint crashes on release builds (tool bug): skip it
          sed -i -E 's/^android \{/android {\n    lint { checkReleaseBuilds = false; abortOnError = false }/' android/app/build.gradle.kts
          # no R8 shrinking in release: it breaks ML libraries that load classes by name
          sed -i -E 's/^( *)signingConfig = signingConfigs\.getByName\("debug"\)/&\n\1isMinifyEnabled = false\n\1isShrinkResources = false/' android/app/build.gradle.kts
          grep -q "isMinifyEnabled = false" android/app/build.gradle.kts || { echo "::error::Could not turn off minify"; exit 1; }
      - name: Build APK
        run: bash .github/scripts/run_and_report.sh flutter build apk --release
      - uses: actions/upload-artifact@v4
        with:
          name: ocr-daily-android-apk
          path: build/app/outputs/flutter-apk/app-release.apk

  windows:
    needs: test
    runs-on: windows-latest
    steps:
      - uses: actions/checkout@v5
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          cache: true
      - name: Generate Windows project files
        run: flutter create --platforms=windows --project-name ocr_daily --org com.ocrdaily .
      - name: Build Windows app
        run: bash .github/scripts/run_and_report.sh flutter build windows --release
      - uses: actions/upload-artifact@v4
        with:
          name: ocr-daily-windows
          path: build/windows/x64/runner/Release/
```

### `.github/scripts/run_and_report.sh`

```bash
#!/usr/bin/env bash
# Run a command. If it fails, post the important part of its output as a
# GitHub annotation (readable through the public API), then fail the step.
set -o pipefail
log=$(mktemp)
"$@" 2>&1 | tee "$log"
code=${PIPESTATUS[0]}
if [ "$code" -ne 0 ]; then
  # long lines (stack traces) are cut to 300 characters so the message fits
  msg=$( (grep -niE -A2 "error|What went wrong|FAILURE|Exception|failed for task|Expected:|Actual:" "$log" | head -80
          echo '--- last lines ---'
          tail -n 40 "$log") | cut -c1-300 | sed 's/%/%25/g; s/\r//g' | awk 'BEGIN{ORS="%0A"}{print}')
  echo "::error title=$* failed::$msg"
fi
exit "$code"
```

### Known build gotchas

- **Same signing key every build**: commit a public debug keystore at `.github/signing/debug.keystore`
  (PKCS12, password `android`, alias `androiddebugkey`; copied from the BookTextFinder project) and copy it to
  `~/.android/debug.keystore` before `flutter build apk`. Otherwise each build has a new random key and the phone
  refuses to install the update over the old app. Never use this key for the Play Store.
- Working native reference on this phone (Realme): `..\..\Text_apk\BookTextFinder` (Kotlin, CameraX,
  ML Kit text-recognition 16.0.1, **debug** APK). Compare with it when camera/OCR misbehaves.
- **R8 breaks Google ML Kit / MediaPipe / Firebase-style libraries** (they find parts by class name):
  the APK builds fine but every call fails on the phone with `NullPointerException ... getClass() on a null
  object reference` and obfuscated names like `vg2.<init>`. The workflow sets `isMinifyEnabled = false` and
  `isShrinkResources = false` in the release build type (and fails if that edit did not apply).
- **Never swallow errors on live/streamed paths**: show the last error on screen, so a phone test reveals it.
- **Android lint crashes** in release builds (`lintVitalAnalyzeRelease`, `NoSuchMethodError ... JavaDocParser`):
  a tool bug. The workflow turns off release lint with `lint { checkReleaseBuilds = false }`.
- **ML Kit text recognition**: the release APK fails R8 with "Missing class ...chinese/japanese/korean/devanagari"
  unless `android/app/proguard-rules.pro` has `-dontwarn com.google.mlkit.vision.text.<script>.**` for each.
- **camera (CameraX)** needs minSdk ≥ 23 (the workflow sets 24).
- Releases are signed with the debug key (fine for sideloading). Play Store needs a keystore stored
  as a GitHub secret.
- iOS needs a macOS runner **and** an Apple Developer account to install on a phone.

## 6. Git

- Pushing to `main` is how code gets built and tested. Commit and push when a change is ready to try,
  and say so in the reply.
- Add files by path (`git add lib test ...`), not `git add .`, so photos/data don't slip in.

## 7. Talking to the user

- Plain language, no jargon. When explaining options, setup or limits, **use a table**
  (what / size / needed? / why; or feature / possible? / how-limits).
- Say clearly what was run and verified and what wasn't (e.g. "built on GitHub, not tried on a phone yet").
- If values were read or produced by Claude rather than by the app, say so.
- After a push, report the build result. On success, say exactly where to download the APK/EXE.

---

## This project: OCR Daily (replace this section in a new project)

Reads handwritten number columns with the camera, offline (Google ML Kit). Proposes a box around
each vertical column of numbers; the user moves/resizes/adds/deletes boxes with a finger and the app
sums what is inside each box, live on the preview. Rightmost box = Amount, next = Qty (decimals = kg).
Capture saves the annotated image; on the photo the user can tap a number to fix or exclude it.

| File | Role |
|---|---|
| `lib/columns.dart` | Pure logic: numbers from OCR words, column proposal (position-from-right per row), sums inside a box |
| `lib/bill_parser.dart` | Pure logic basics: `Dec` exact decimals, rows by height, dash split, digit look-alikes, `16+16` |
| `lib/bill_painter.dart` | `ViewMap` (image to view) + drawing for preview and saved image |
| `lib/column_editor.dart` | Drag/resize/long-press boxes, in image coordinates |
| `lib/ocr_service.dart` | ML Kit for camera frames (NV21) and photo files |
| `lib/live_scan_page.dart` | Live camera + capture |
| `lib/result_page.dart` | Photo: adjust boxes, fix numbers, save to gallery |
| `lib/manual_page.dart`, `lib/calc.dart` | Type/paste fallback (used on Windows) |
| `lib/digit_reader.dart` | Pure logic: ink → lines → characters → words inside a box; grow auto boxes; merge with ML Kit |
| `lib/digit_model.dart` | Pure-Dart CNN inference; `toMnist` must match `to_input` in `tools/train_digits.py` |
| `lib/digit_service.dart` | Loads `assets/models/digits.bin` |
| `tools/train_digits.py` | CI job `model` trains it (cached by script hash); artifact `digit-model` is copied into `assets/models/` and `test/fixtures/` by every job. Not committed. |

Repo: https://github.com/naveenmcvtemp-byte/Flutter-OCR-daily
