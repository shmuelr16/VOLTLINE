<p align="center">
  <img src="docs/logo.png" alt="VOLTLINE" width="820">
</p>

<p align="center">
  <a href="https://github.com/shmuelr16/VOLTLINE/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/shmuelr16/VOLTLINE?style=for-the-badge&color=22d3ee&labelColor=0b1220"></a>
  <a href="https://github.com/shmuelr16/VOLTLINE/releases"><img alt="Downloads" src="https://img.shields.io/github/downloads/shmuelr16/VOLTLINE/total?style=for-the-badge&color=e040fb&labelColor=0b1220"></a>
  <a href="https://github.com/shmuelr16/VOLTLINE/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/shmuelr16/VOLTLINE/ci.yml?branch=main&style=for-the-badge&label=tests&labelColor=0b1220"></a>
  <br>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-white?style=for-the-badge&logo=apple&logoColor=white&labelColor=0b1220">
  <img alt="Apple Silicon and Intel" src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-22d3ee?style=for-the-badge&labelColor=0b1220">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-5.9%2B-F05138?style=for-the-badge&logo=swift&logoColor=white&labelColor=0b1220">
  <img alt="Metal" src="https://img.shields.io/badge/Rendering-Metal-8b5cf6?style=for-the-badge&labelColor=0b1220">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/github/license/shmuelr16/VOLTLINE?style=for-the-badge&color=facc15&labelColor=0b1220"></a>
</p>

<p align="center">
  <b>Neon light-bike arena battles and street races, built as a native Mac app.</b><br>
  <a href="#download-and-install">Download</a> ·
  <a href="#how-to-play">How to play</a> ·
  <a href="#game-modes">Modes</a> ·
  <a href="#vehicles">Vehicles</a> ·
  <a href="#build-from-source">Build</a> ·
  <a href="#עברית">עברית</a>
</p>

<p align="center">
  <img src="docs/screenshots/race-car.jpg" alt="Racing the Phantom GT through the city" width="900">
</p>

## What is VOLTLINE?

You ride inside **the Vault**, a digital city built inside a giant processor. Every vehicle leaves a solid
wall of light behind it. In the arena, make your rivals crash into your wall and be the last one riding.
On the street circuits, race them lap after lap, draft behind them and slingshot past.

VOLTLINE is a native macOS app written in Swift, with a custom Metal renderer. There are no asset files:
the bikes, cars, riders, city, billboards, music and sound effects are all generated in code when the game starts.

**Highlights**

- 4 arenas and 5 race tracks, with AI rivals at three difficulty levels
- 5 light bikes and 2 cars, each with an armored rider or driver that leans into corners and tucks under boost
- True first-person view in every vehicle, plus chase, tactical and replay cameras
- Split-screen for two players on one Mac, keyboard and game controllers (Xbox, PlayStation)
- HDR rendering, wet reflective floor, bloom, rain, motion blur and four graphics presets
- Original synthwave soundtrack synthesized in real time, or play your own music files
- Slow-motion round replays and a hologram ghost of your best lap

## Screenshots

| | |
|---|---|
| ![Bike leaning into a turn](docs/screenshots/bike-lean.jpg) | ![Rider tucked under boost](docs/screenshots/bike-boost-tuck.jpg) |
| *The rider hangs off into the corner* | *Boost: the rider tucks in* |
| ![Car with glass canopy and interior](docs/screenshots/car-interior.jpg) | ![First-person view from the car](docs/screenshots/first-person-car.jpg) |
| *Phantom GT: glass canopy, full interior* | *First-person view behind the yoke* |
| ![Neon Oval race track](docs/screenshots/race-neon-oval.jpg) | ![Serpent race track](docs/screenshots/race-serpent.jpg) |
| *Neon Oval* | *Serpent* |
| ![Rotor arena from the tactical camera](docs/screenshots/arena-rotor.jpg) | ![Stack Terminal arena](docs/screenshots/arena-stack.jpg) |
| *Rotor arena, tactical camera* | *Stack Terminal arena* |
| ![Two-player split screen](docs/screenshots/split-screen.jpg) | ![Main menu backdrop](docs/screenshots/menu.jpg) |
| *Split screen for two players* | *Main menu* |

## Download and install

### macOS (Apple Silicon and Intel)

1. Download **[VOLTLINE-macOS.dmg](https://github.com/shmuelr16/VOLTLINE/releases/latest/download/VOLTLINE-macOS.dmg)**
   from the [latest release](https://github.com/shmuelr16/VOLTLINE/releases/latest).
   A `.zip` of the app is there too.
2. Open the DMG and drag **VOLTLINE** into **Applications**.
3. Open VOLTLINE from Launchpad, Spotlight or the Applications folder.

**First launch.** The app is not notarized by Apple, so macOS blocks it the first time. To allow it:

- macOS 15 or later: try to open it once, then go to **System Settings → Privacy & Security**, scroll down
  and click **Open Anyway** next to VOLTLINE.
- macOS 14: right-click VOLTLINE in Applications, choose **Open**, then **Open** again.
- Or in Terminal: `xattr -dr com.apple.quarantine /Applications/VOLTLINE.app`

**Requirements:** macOS 14 Sonoma or later, on any Mac that runs it (Apple Silicon or Intel).
Integrated graphics are fine: pick the Medium or Low preset on older Intel Macs.

### Windows

There is no Windows version. VOLTLINE is built on Apple frameworks (Metal, SwiftUI, AppKit,
AVFoundation, GameController), so it runs only on macOS. A Windows version would need a separate port of
the renderer, audio, input and menus.

## How to play

| Action | Player 1 | Player 2 (split screen) | Game controller |
|---|---|---|---|
| Steer / turn | A, D (or ← →) | ← → | Left stick, D-pad, LB / RB |
| Boost | W, Space, Shift | ↑ | RT or Ⓐ |
| Brake | S | ↓ | LT or Ⓑ |
| Change camera | C | / | Ⓨ |
| Pause | Esc | | Menu |

Keys can be rebound in **Settings → Key Bindings**. Controllers work everywhere, including the menus.

**Tips**

- **Boost** uses energy (the bar in the HUD). It refills slowly on its own, faster in races, and instantly
  from golden energy cells in the arena. Boosting makes your trail thinner.
- **Slipstream**: ride close behind another vehicle to gain speed and refill boost energy. Draft, then boost
  out to the side to overtake.
- **Classic** steering turns 90° per key tap, like the old arcade games. **Free** steering is analog.
  Races always use free steering.
- Your own trail is safe for the last few meters only. Everything else is a wall.

## Game modes

**Arena.** The last vehicle running wins the round, the first to 3 rounds wins the match.
After each round a slow-motion replay shows the crash.

| Arena | What happens |
|---|---|
| Grid Core | Flat open grid. Pure reflexes. |
| Stack Terminal | Raised deck, ramps and jump kickers. |
| Rotor | The floor spins. Sweeper beams patrol. |
| Collapse | Firewalls close in every second. |

**Race.** Laps through the city with checkpoints, split times and a hologram ghost of your best lap.

| Track | Character |
|---|---|
| Vault Loop | Fast sweepers around the core district. |
| Cache Run | Tight switchbacks through the cache blocks. |
| Neon Oval | Flat-out superspeedway. Draft, then slingshot past. |
| Skyline Sprint | Long straights, hairpins at both ends, a chicane. |
| Serpent | Flowing esses along the data river. |

**Split screen.** Two players on one Mac (keyboard plus controller, or two controllers), in the arena or in a race.

**Cameras.** Chase, high tactical, first person (cockpit), and an automatic replay camera.
In first person the view follows the rider's head into the turn.

## Vehicles

Win matches to earn points, then unlock vehicles and trail colors in the **Garage**.

| Vehicle | Type | Unlock | Top speed* | Character |
|---|---|---|---|---|
| Vanta | Light bike | Free | 108 km/h | Factory runner. Balanced, honest, deadly. |
| Arc Lancer | Light bike | 1,500 | 119 km/h | Long wheelbase spear. Built for straights. |
| Helix | Light bike | 3,000 | 110 km/h | Twin-cell reactor. Boost for days. |
| Phantom GT | Light car | 4,000 | 115 km/h | Glass-roof coupe. Two seats, one purpose. |
| Nova Ray | Light bike | 5,000 | 112 km/h | Short, twitchy, turns on a pixel. |
| Wraith-X | Light bike | 8,000 | 122 km/h | Prototype hull. Top of every chart. |
| Monolith | Light car | 10,000 | 126 km/h | Armored grand tourer. Heavy, fast, unbothered. |

\* Base top speed without boost. Human riders get a 30% speed edge over AI rivals, and boost adds about 75% more.

## Settings

- **Graphics**: Low, Medium, High, Ultra presets (resolution, reflections, rain, bloom, city density),
  frame rate cap, motion blur, FPS counter, full screen.
- **Audio**: master, music and effects volume, music source.
- **Controls**: default camera, key bindings.
- **Match setup** (before each match): difficulty, number of rivals, laps, trail lifetime, steering style.

Progress and settings are saved in `~/Library/Application Support/VOLTLINE/`.

### Play your own music

**Settings → OPEN MUSIC FOLDER** opens `~/Library/Application Support/VOLTLINE/Music/`.
Put your own audio files there (mp3, m4a, aac, wav, aiff, caf or flac) and set **Settings → MUSIC** to
**MY FILES**: they play shuffled in place of the built-in songs. With an empty folder the built-in songs play.

## Build from source

Requires macOS 14 or later and Xcode 15 or later (Swift 5.9+). No other dependencies.

```sh
git clone https://github.com/shmuelr16/VOLTLINE.git
cd VOLTLINE
scripts/build_app.sh             # universal build, installs to /Applications and launches
swift test -c release            # headless simulation tests
scripts/package_release.sh       # dist/VOLTLINE-macOS.dmg and .zip for a release
```

`scripts/build_app.sh --no-install --no-open` only builds `build/VOLTLINE.app`.

**Self-test.** `VOLTLINE.app/Contents/MacOS/Voltline --selftest --shots <dir>` compiles every shader,
simulates every mode with AI riders, renders frames offscreen and writes PNGs (the screenshots above come
from it). `VOLTLINE_PRESET=low|medium|high|ultra` picks the graphics preset.

### How it is built

| Part | Where |
|---|---|
| Simulation (physics, trails, AI, arenas, tracks, races, replays, saves) | `Sources/VoltlineCore` (no AppKit or Metal, unit tested) |
| Renderer: HDR, planar reflections, bloom, instancing, GPU rider pose blending | `Sources/Voltline/Render` |
| Procedural vehicles, riders and wheels | `Sources/Voltline/Render/Vehicles.swift` |
| Real-time synthesizer for music and sound | `Sources/Voltline/Audio` |
| SwiftUI menus and HUD | `Sources/Voltline/UI` |
| App icon, logo and share image generators | `Tools/` |

More detail in [`CLAUDE.md`](CLAUDE.md).

## Originality

All names, vehicle designs, the city, the logo and the music are original to this project.
VOLTLINE is not affiliated with any film, game or studio.

## License

[MIT](LICENSE)

---

<div dir="rtl">

## עברית

**VOLTLINE** הוא משחק אופנועי אור עתידני למק: קרבות בזירה ומרוצים ברחובות העיר, כאפליקציה נייטיב.

רוכבים בתוך **הכספת**, עיר דיגיטלית שבנויה בתוך מעבד ענק. כל רכב משאיר מאחוריו קיר אור מוצק.
בזירה, גורמים ליריבים להתנגש בקיר שלך ונשארים אחרונים על הכביש. במסלולים, מתחרים בהם הקפה אחרי הקפה,
נצמדים מאחוריהם ועוקפים.

המשחק כתוב ב־Swift עם מנוע רינדור Metal משלו. אין בו קובצי גרפיקה או סאונד: האופנועים, המכוניות, הרוכבים,
העיר, השלטים, המוזיקה והאפקטים נוצרים כולם בקוד כשהמשחק עולה.

### מה יש במשחק

- 4 זירות ו־5 מסלולי מרוץ, עם יריבי AI בשלוש רמות קושי
- 5 אופנועי אור ו־2 מכוניות, עם רוכב או נהג משוריין שנשען לתוך הפניות ומתכופף בבוסט
- מבט גוף ראשון אמיתי בכל רכב, וגם מצלמת מרדף, מבט טקטי ושידור חוזר
- מסך מפוצל לשני שחקנים על מק אחד, מקלדת ושלטים (Xbox, PlayStation)
- רינדור HDR, רצפה רטובה עם השתקפויות, זוהר, גשם, טשטוש תנועה וארבע רמות גרפיקה
- פסקול סינת'ווייב מקורי שנוצר בזמן אמת, או מוזיקה משלך
- שידור חוזר בהילוך איטי בסוף כל סיבוב, והולוגרמה של ההקפה הטובה ביותר שלך

### הורדה והתקנה

**מק (Apple Silicon ו־Intel):**

1. מורידים את **[VOLTLINE-macOS.dmg](https://github.com/shmuelr16/VOLTLINE/releases/latest/download/VOLTLINE-macOS.dmg)**
   מ[הגרסה האחרונה](https://github.com/shmuelr16/VOLTLINE/releases/latest). יש שם גם קובץ `.zip`.
2. פותחים את ה־DMG וגוררים את **VOLTLINE** לתיקיית **Applications**.
3. פותחים את VOLTLINE מ־Launchpad, מ־Spotlight או מתיקיית Applications.

**פתיחה ראשונה:** האפליקציה לא עברה אישור (notarization) של אפל, ולכן macOS חוסם אותה בפעם הראשונה.

- macOS 15 ומעלה: מנסים לפתוח פעם אחת, ואז **הגדרות מערכת ← פרטיות ואבטחה**, גוללים למטה ולוחצים
  **Open Anyway / פתח בכל זאת** ליד VOLTLINE.
- macOS 14: קליק ימני על VOLTLINE בתיקיית Applications, **Open**, ושוב **Open**.
- או בטרמינל: `xattr -dr com.apple.quarantine /Applications/VOLTLINE.app`

**דרישות:** macOS 14 Sonoma ומעלה. עובד גם על מקים עם מעבד Intel וכרטיס מסך מובנה (מומלץ Medium או Low).

**Windows:** אין גרסת Windows. המשחק בנוי על ספריות של אפל (Metal, SwiftUI, AppKit, AVFoundation),
ולכן רץ רק על macOS. גרסת Windows תדרוש לכתוב מחדש את הרינדור, הסאונד, הקלט והתפריטים.

### איך משחקים

| פעולה | שחקן 1 | שחקן 2 (מסך מפוצל) | שלט |
|---|---|---|---|
| היגוי / פנייה | A, D (או ← →) | ← → | סטיק שמאלי, D-pad, LB / RB |
| בוסט | W, רווח, Shift | ↑ | RT או Ⓐ |
| בלימה | S | ↓ | LT או Ⓑ |
| החלפת מצלמה | C | / | Ⓨ |
| השהיה | Esc | | Menu |

אפשר לשנות מקשים ב־**Settings → Key Bindings**. שלטים עובדים בכל מקום, כולל בתפריטים.

**טיפים**

- **בוסט** צורך אנרגיה (הפס במסך). היא מתמלאת לאט לבד, מהר יותר במרוצים, ומיד מתאי אנרגיה זהובים בזירה.
  בבוסט השובל שלך דק יותר.
- **יניקת אוויר (Slipstream):** נוסעים צמוד מאחורי רכב אחר, מקבלים מהירות ואנרגיה לבוסט, ואז יוצאים
  הצידה עם בוסט ועוקפים.
- היגוי **Classic** מסובב 90° בכל לחיצה, כמו במשחקי ארקייד ישנים. היגוי **Free** הוא היגוי רציף.
  במרוצים ההיגוי תמיד Free.
- רק המטרים האחרונים של השובל שלך בטוחים. כל השאר הוא קיר.

### מצבי משחק

**זירה:** הרכב האחרון שנשאר זוכה בסיבוב, הראשון ל־3 סיבובים זוכה במשחק. אחרי כל סיבוב יש שידור חוזר בהילוך איטי.
הזירות: Grid Core (שטוחה ופתוחה), Stack Terminal (במה מוגבהת, רמפות וקפיצות), Rotor (רצפה מסתובבת
עם קורות סורקות), Collapse (חומות אש שנסגרות פנימה כל שנייה).

**מרוץ:** הקפות בעיר עם נקודות ביקורת, זמני ביניים והולוגרמה של ההקפה הטובה ביותר שלך.
המסלולים: Vault Loop (סיבובים מהירים סביב מרכז העיר), Cache Run (פניות חדות בין הבלוקים),
Neon Oval (אובל מהיר במיוחד, טוב לעקיפות ביניקת אוויר), Skyline Sprint (ישורות ארוכות, פניות פרסה
בשני הקצוות ושיקנה), Serpent (פיתולים זורמים לאורך נהר הנתונים).

**מסך מפוצל:** שני שחקנים על מק אחד, בזירה או במרוץ.

**מצלמות:** מרדף, מבט טקטי מלמעלה, גוף ראשון (מבט מתוך הקסדה שנוטה לתוך הפנייה), ושידור חוזר אוטומטי.

### רכבים

מרוויחים נקודות במשחקים ופותחים רכבים וצבעי שובל ב**מוסך (Garage)**: חמישה אופנועים (Vanta, Arc Lancer,
Helix, Nova Ray, Wraith-X) ושתי מכוניות (Phantom GT עם גג זכוכית ופנים מלא, ו־Monolith המשוריינת).
לכל רכב מהירות, שליטה ובוסט שונים. לשחקן יש יתרון מהירות של 30% על יריבי ה־AI.

### הגדרות

רמות גרפיקה (Low, Medium, High, Ultra), הגבלת קצב פריימים, טשטוש תנועה, מונה FPS, מסך מלא, עוצמות קול,
מקור המוזיקה, רמת קושי, מספר יריבים, מספר הקפות, משך השובל, סוג ההיגוי, מצלמת ברירת מחדל ומקשים.
ההתקדמות וההגדרות נשמרות ב־`~/Library/Application Support/VOLTLINE/`.

**מוזיקה משלך:** **Settings → OPEN MUSIC FOLDER** פותח את התיקייה
`~/Library/Application Support/VOLTLINE/Music/`. שמים שם קבצי שמע שלך (mp3, m4a, aac, wav, aiff, caf, flac)
ומעבירים את **Settings → MUSIC** ל־**MY FILES**: הם יתנגנו בסדר אקראי במקום השירים המובנים.
כשהתיקייה ריקה מתנגנים השירים המובנים.

### בנייה מקוד המקור

דרוש macOS 14 ומעלה ו־Xcode 15 ומעלה (Swift 5.9+). אין תלויות נוספות.

```sh
git clone https://github.com/shmuelr16/VOLTLINE.git
cd VOLTLINE
scripts/build_app.sh             # בנייה אוניברסלית, התקנה ל־/Applications והפעלה
swift test -c release            # בדיקות סימולציה
scripts/package_release.sh       # dist/VOLTLINE-macOS.dmg ו־zip לגרסה
```

### מקוריות ורישיון

כל השמות, עיצובי הרכבים, העיר, הלוגו והמוזיקה מקוריים לפרויקט הזה. VOLTLINE לא קשור לשום סרט, משחק או אולפן.
רישיון [MIT](LICENSE).

</div>
