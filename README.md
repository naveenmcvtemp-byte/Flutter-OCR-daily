# OCR Daily

Point the phone camera at a handwritten bill (`item - qty - amount` on each line).
The app reads it on the phone (no internet), boxes the **QTY** and **AMOUNT** columns,
works out sums like `16+16` and `2x10`, and shows the totals live on the camera view.
The round button saves the annotated picture to the gallery. On the next screen you
can tap any wrong number to fix it and save again.

Nothing is built on the laptop: GitHub Actions builds the Android APK and the Windows EXE.

## Files

| File | What it is |
|---|---|
| `lib/live_scan_page.dart` | Live camera screen: boxes + totals over the preview, capture button |
| `lib/result_page.dart` | Captured/opened photo: check, tap to fix, add/delete items, save |
| `lib/bill_parser.dart` | The logic: rows, qty vs amount, kg vs pcs, `16+16`, exact totals |
| `lib/bill_painter.dart` | Draws boxes, column zones and the totals panel |
| `lib/ocr_service.dart` | On-device OCR (Google ML Kit) for camera frames and photos |
| `lib/manual_page.dart`, `lib/calc.dart` | Type/paste text and add numbers (Windows uses this) |
| `test/` | Checks for the logic; run on GitHub before each build |
| `.github/workflows/build.yml` | The GitHub Actions build |

## Rules the app uses

- A line is split at dashes. From the right: **amount**, then **quantity**, the rest is the item name.
- A quantity with a decimal point (`.420`, `1.150`) is **kg**; otherwise **pieces**.
- Amounts may be sums: `16+16` = 32, `22+22+22` = 66, `2x10` = 20.
- Lines without a name, quantity and amount (headings, the written total) are skipped.

## Get the app

1. Push to `main` on GitHub.
2. Open the repo's **Actions** tab and wait 5–10 minutes for the run to finish (green tick).
3. Open the run and scroll down to **Artifacts**:
   - `ocr-daily-android-apk`: unzip it and install the `.apk` on your phone (allow "install unknown apps" once).
   - `ocr-daily-windows`: unzip it and run `ocr_daily.exe`. Keep it next to the other files in that folder.

On Windows there's no OCR: type or paste text and the numbers are added up.

## If a build fails

The error is shown at the top of the failed run (Annotations). Copy it and paste it to Claude.
