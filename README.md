# fiLm

A Flutter app for tracking your movie bookings. Import a screenshot of a
ticket confirmation, the app reads the details with on-device OCR, you
confirm/edit, and everything is saved locally with optional TMDB enrichment
(poster, rating, release date) and one-tap CSV export.

## Features

- Import a ticket screenshot from the gallery
- On-device OCR (Google ML Kit) — no network needed, no images leave the phone
- Heuristic parsing of movie title, cinema, date/time, seats, booking ref, price
- TMDB lookup to attach poster and rating (optional — graceful degradation if no key)
- Edit any field before saving
- SQLite storage with a list / detail / edit flow
- Personal 0–10 rating and notes
- One-tap CSV export via the system share sheet

## Stack

- Flutter 3.19+
- `google_mlkit_text_recognition` for OCR
- `sqflite` for local storage
- `image_picker` to grab the screenshot
- `http` + TMDB v3 API for enrichment
- `csv` + `share_plus` for export
- `flutter_dotenv` for the TMDB key

## Project layout

```
lib/
  main.dart                       app entry
  models/
    booking.dart                  the data model
  services/
    database_service.dart         sqflite wrapper
    ocr_service.dart              ML Kit + parsing heuristics
    tmdb_service.dart             TMDB v3 search client
    csv_service.dart              export + share
  screens/
    home_screen.dart              list + import FAB + export action
    edit_booking_screen.dart      confirm OCR / edit booking
    booking_detail_screen.dart    read view
```

## Setup

1. Install the Flutter SDK (3.19 or newer) and make sure `flutter doctor` is green.
2. From the project root:
   ```bash
   flutter create .              # generates the platform folders if missing
   flutter pub get
   ```
   The `flutter create .` step fills in `android/`, `ios/`, and the rest of the
   platform scaffolding around the `lib/` code shipped here. The existing
   `android/app/src/main/AndroidManifest.xml` will be preserved.
3. Copy `.env.example` to `.env` and paste your TMDB v3 API key (free at
   https://www.themoviedb.org/settings/api). Skipping this step is fine — the
   app still works, just without poster/rating enrichment.
4. iOS only: append the contents of `ios/Runner/Info.plist.additions` to
   `ios/Runner/Info.plist` so image_picker has photo-library permission.
5. Run:
   ```bash
   flutter run
   ```

## How OCR parsing works

`OcrService` runs ML Kit's text recogniser on the picked image and then
applies a set of forgiving heuristics — no single layout works across AMC,
Cineworld, Vue, GSC, etc. so the parser favours recall over precision and
expects the user to clean up before saving. Heuristics include:

- **Title**: line directly after a "Movie/Film/Title:" label, otherwise the
  longest mostly-uppercase line in the top half (most apps render the title
  big & bold).
- **Cinema**: well-known chain keywords (AMC, Regal, Vue, Odeon, IMAX, GSC,
  TGV, PVR, Hoyts, …) or a "Cinema/Theatre/Location:" label.
- **Date/time**: a battery of `DateFormat` patterns covering `d MMM yyyy
  HH:mm`, `dd/MM/yyyy h:mm a`, ISO, etc.
- **Seats**: explicit "Seat:" labels or a small cluster of seat-shaped tokens
  like `F12, F13`.
- **Price/currency**: largest currency-tagged number (avoids matching seat IDs).
- **Booking ref**: anything after `Booking/Order/Ref/Conf #`.

If a field can't be detected confidently it's left empty. The edit screen
includes an expandable "Raw OCR text" section so you can see exactly what
the recogniser saw and copy/paste from it if needed.

## Schema

```sql
CREATE TABLE bookings (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  movie_title TEXT NOT NULL,
  cinema TEXT,
  screen TEXT,
  show_datetime TEXT,        -- ISO 8601
  seats TEXT,
  booking_ref TEXT,
  price REAL,
  currency TEXT,
  tmdb_id INTEGER,
  poster_path TEXT,
  tmdb_rating REAL,
  user_rating REAL,
  notes TEXT,
  source_image_path TEXT,
  created_at TEXT NOT NULL
);
```

Bump `_dbVersion` in `database_service.dart` and add the migration to
`_onUpgrade` if you change this.

## CSV export

The export action in the app bar writes
`film_bookings_<timestamp>.csv` into the app's documents directory and
hands it to the system share sheet. Columns match the schema above.

## Notes / next steps

- A "lookup TMDB" search picker (instead of just best-match) would help when
  the OCR title is slightly wrong.
- Could add an iCloud / Google Drive backup of the SQLite file.
- A statistics screen (movies-per-month, total spend, average rating) would
  be a small follow-up.
