# VOLTLINE

A futuristic light-bike arena game for macOS. Ride inside **the Vault**, a digital city built inside a giant
processor, leave solid walls of light behind you and make your rivals crash into them.

Native app: Swift, SwiftUI and Metal. Everything (bikes, city, billboards, music and sound) is generated in code.

## Play

Open **VOLTLINE** from Launchpad, Spotlight or `/Applications`.

| Action | Player 1 | Player 2 (split screen) | Controller |
|---|---|---|---|
| Steer / turn | A, D (or ← →) | ← → | Left stick / D-pad / LB RB |
| Boost | W, Space, Shift | ↑ | RT or Ⓐ |
| Brake | S | ↓ | LT or Ⓑ |
| Camera | C | / | Ⓨ |
| Pause | Esc | | Menu |

Keys can be rebound in **Settings → Key Bindings**. Xbox and PlayStation controllers work everywhere,
including the menus.

### Modes

- **Arena**: last bike running wins the round, first to 3 rounds wins the match. Four arenas: Grid Core
  (flat), Stack Terminal (raised deck, ramps, jump kickers), Rotor (spinning floor with sweeper beams) and
  Collapse (firewalls close in). Classic 90° turns or free steering. Golden energy cells refill boost; boosting
  makes your trail thinner. Trail lifetime is configurable. After each round you get a slow-motion replay.
- **Race**: two tracks through the city with checkpoints, lap times and a hologram ghost of your best lap.
- **Split screen**: two players on one Mac (keyboard + controller), arena or race.
- **Garage**: five bikes with different speed, handling and boost, plus trail colors. Unlock them with
  points earned in matches.
- **Cameras**: chase, high tactical, cockpit, and an automatic replay camera.

### Settings

Graphics presets (Low, Medium, High, Ultra), frame rate cap, motion blur, FPS counter, full screen,
master / music / effects volume, default camera and key bindings. Progress and settings are saved in
`~/Library/Application Support/VOLTLINE/`.

Your own music: Settings > OPEN MUSIC FOLDER opens `~/Library/Application Support/VOLTLINE/Music/`.
Audio files you put there (mp3, m4a, aac, wav, aiff, caf, flac) play shuffled instead of the built-in
songs while Settings > MUSIC is set to MY FILES. With an empty folder the built-in songs play.

## Build from source

Requires Xcode 15 or later (Swift 5.9+), macOS 14+.

```sh
scripts/build_app.sh          # builds, installs to /Applications and launches
swift test -c release         # simulation tests
```

See `CLAUDE.md` for the architecture.

---

# VOLTLINE (עברית)

משחק אופנועי אור עתידני ל־macOS. רוכבים בתוך **הכספת**, עיר דיגיטלית שבנויה בתוך מעבד ענק, משאירים
מאחור קירות אור מוצקים, וגורמים ליריבים להתנגש בהם.

אפליקציה נייטיב: Swift, SwiftUI ו־Metal. הכול (האופנועים, העיר, השלטים, המוזיקה והסאונד) נוצר בקוד.

## איך משחקים

פותחים את **VOLTLINE** מ־Launchpad, מ־Spotlight או מתיקיית `/Applications`.

| פעולה | שחקן 1 | שחקן 2 (מסך מפוצל) | שלט |
|---|---|---|---|
| היגוי / פנייה | A, D (או ← →) | ← → | סטיק שמאלי / D-pad / LB RB |
| בוסט | W, רווח, Shift | ↑ | RT או Ⓐ |
| בלימה | S | ↓ | LT או Ⓑ |
| מצלמה | C | / | Ⓨ |
| השהיה | Esc | | Menu |

אפשר לשנות מקשים ב־**Settings → Key Bindings**. שלטי Xbox ו־PlayStation עובדים בכל מקום, כולל בתפריטים.

### מצבי משחק

- **זירה (Arena)**: האופנוע האחרון שנשאר זוכה בסיבוב, הראשון ל־3 סיבובים זוכה במשחק. ארבע זירות:
  Grid Core (שטוחה), Stack Terminal (במה מוגבהת, רמפות וקפיצות), Rotor (רצפה מסתובבת עם קורות סורקות)
  ו־Collapse (חומות אש שנסגרות פנימה). פניות קלאסיות של 90° או היגוי חופשי. תאי אנרגיה זהובים ממלאים את
  הבוסט, ובוסט הופך את השובל לדק יותר. אפשר לקבוע כמה זמן השובל נשאר. אחרי כל סיבוב מוצג שידור חוזר בהילוך איטי.
- **מרוץ (Race)**: שני מסלולים בעיר עם נקודות ביקורת, זמני הקפה והולוגרמה של ההקפה הטובה ביותר שלך.
- **מסך מפוצל**: שני שחקנים על מק אחד (מקלדת + שלט), בזירה או במרוץ.
- **מוסך (Garage)**: חמישה אופנועים עם מהירות, שליטה ובוסט שונים, וצבעי שובל. פותחים אותם בנקודות
  שמרוויחים במשחקים.
- **מצלמות**: מרדף, מבט טקטי מלמעלה, תא הנהג, ומצלמת שידור חוזר אוטומטית.

### הגדרות

רמות גרפיקה (Low, Medium, High, Ultra), הגבלת קצב פריימים, טשטוש תנועה, מונה FPS, מסך מלא, עוצמת קול
כללית / מוזיקה / אפקטים, מצלמת ברירת מחדל ומקשים. ההתקדמות וההגדרות נשמרות ב־
`~/Library/Application Support/VOLTLINE/`.

מוזיקה משלך: הגדרות > OPEN MUSIC FOLDER פותח את `~/Library/Application Support/VOLTLINE/Music/`.
קבצי שמע שתשים שם (mp3, m4a, aac, wav, aiff, caf, flac) מתנגנים בסדר אקראי במקום השירים המובנים,
כל עוד הגדרות > MUSIC על MY FILES. כשהתיקייה ריקה מתנגנים השירים המובנים.

## בנייה מקוד המקור

דרוש Xcode 15 ומעלה (Swift 5.9+), macOS 14+.

```sh
scripts/build_app.sh          # בונה, מתקין ל־/Applications ומפעיל
swift test -c release         # בדיקות סימולציה
```

הארכיטקטורה מתוארת ב־`CLAUDE.md`.
