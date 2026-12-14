# OCR Daily

Point the phone camera at a page with numbers written in columns (a bill: `item - qty - amount`,
or just a list). The app reads it on the phone (no internet), puts a **box around each vertical
column of numbers** and shows the **sum of everything inside each box**, live on the camera view.

- Boxes are yours to set: **drag** to move, drag a **corner** to resize, **long-press** to delete,
  **+** to add one. Once you touch a box it stays where you put it; **Auto** gives automatic boxes again.
- With two or more boxes, the rightmost is **Amount** (Rs.), the next one **Qty** (whole numbers = pcs,
  decimals like `.420` = kg). One box = **Total**.
- Sums like `16+16` and `2x10` are worked out.
- **Handwriting model**: inside the boxes the app also reads the numbers with its own small network,
  trained on handwritten digits (MNIST) by GitHub when the app is built. It catches numbers ML Kit
  misses. When it isn't sure, it shows a red guess like `40?` that is **not** added until you tap it and confirm.
  Automatic boxes grow up and down to cover the whole column of writing.
- The round button saves the picture with boxes and totals to **Gallery › OCR Daily**, then opens it:
  adjust boxes, **tap a number** to fix it or leave it out, and save again.

## Files

| File | What it is |
|---|---|
| `lib/live_scan_page.dart` | Live camera screen: column boxes + sums over the preview, capture button |
| `lib/columns.dart` | The logic: find numbers, propose column boxes, sum what is inside a box |
| `lib/column_editor.dart` | Finger controls: move / resize / delete boxes |
| `lib/result_page.dart` | Captured/opened photo: adjust boxes, tap to fix numbers, save |
| `lib/bill_parser.dart` | Basics: rows by height, split at dashes, digit look-alikes, `16+16`, exact decimals |
| `lib/bill_painter.dart` | Draws boxes, counted numbers, sums and the totals panel |
| `lib/ocr_service.dart` | On-device OCR (Google ML Kit) for camera frames and photos |
| `lib/digit_reader.dart` | Handwriting reader: finds ink in a box, splits it into characters and numbers |
| `lib/digit_model.dart` | The digit network itself, in plain Dart (no native code) |
| `lib/digit_service.dart` | Loads the trained model file inside the app |
| `tools/train_digits.py` | Trains the model on GitHub (MNIST + `+`/`x`); the build stops if accuracy is under 96 % |
| `lib/manual_page.dart`, `lib/calc.dart` | Type/paste text and add numbers (Windows uses this) |
| `test/` | Checks for the logic; run on GitHub before each build |
| `.github/workflows/build.yml` | The GitHub Actions build |

## Get the app

1. Push to `main` on GitHub.
2. Open the repo's **Actions** tab and wait 5–10 minutes for the run to finish (green tick).
3. Open the run and scroll down to **Artifacts**:
   - `ocr-daily-android-apk`: unzip it and install the `.apk` on your phone (allow "install unknown apps" once).
   - `ocr-daily-windows`: unzip it and run `ocr_daily.exe`. Keep it next to the other files in that folder.

On Windows there's no OCR: type or paste text and the numbers are added up.

## If a build fails

The error is shown at the top of the failed run (Annotations). Copy it and paste it to Claude.
