<div align="center">
  <img src="safecity/assets/logo.png" alt="SafeCity — Safer Communities. Smarter Cities." width="440" />

  <h1>SafeCity</h1>

  <!-- Status & Verification Badges -->
  <p>
    <img src="https://img.shields.io/badge/MODULES-8%2F8%20BUILT-197A5B?style=for-the-badge" alt="Modules 8/8 Built" />
    <img src="https://img.shields.io/badge/APP%20TESTS-135%20PASSING-197A5B?style=for-the-badge&logo=flutter&logoColor=white" alt="App Tests 135 Passing" />
    <img src="https://img.shields.io/badge/FLUTTER%20ANALYZE-0%20ISSUES-0F766E?style=for-the-badge" alt="Flutter Analyze 0 Issues" />
    <img src="https://img.shields.io/badge/ON--DEVICE%20AI-6%20TFLITE%20MODELS-197A5B?style=for-the-badge" alt="6 On-Device TFLite Models" />
  </p>

  <!-- Tech Stack Chips -->
  <p>
    <img src="https://img.shields.io/badge/Flutter-3.32.2-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter 3.32.2" />
    <img src="https://img.shields.io/badge/Dart-3.8.1-0175C2?style=flat-square&logo=dart&logoColor=white" alt="Dart 3.8.1" />
    <img src="https://img.shields.io/badge/Firebase-Auth%20%C2%B7%20Firestore%20%C2%B7%20FCM-DD2C00?style=flat-square&logo=firebase&logoColor=white" alt="Firebase" />
    <img src="https://img.shields.io/badge/TensorFlow%20Lite-MobileNetV2%20%C2%B7%20YOLOv8n-FF6F00?style=flat-square&logo=tensorflow&logoColor=white" alt="TensorFlow Lite" />
    <img src="https://img.shields.io/badge/Cloudflare%20Workers-SOS%20%26%20Push-F38020?style=flat-square&logo=cloudflare&logoColor=white" alt="Cloudflare Workers" />
    <img src="https://img.shields.io/badge/Cloudinary-Image%20Evidence-3448C5?style=flat-square&logo=cloudinary&logoColor=white" alt="Cloudinary" />
    <img src="https://img.shields.io/badge/Python-AI%20Training-3776AB?style=flat-square&logo=python&logoColor=white" alt="Python" />
  </p>

  <!-- Platform & Capability Tags -->
  <p>
    <img src="https://img.shields.io/badge/platforms-Android%20%C2%B7%20iOS%20%C2%B7%20Web-D97706?style=flat-square" alt="Platforms" />
    <img src="https://img.shields.io/badge/maps%20%26%20routing-Google%20Maps%20%C2%B7%20Geoapify%20%C2%B7%20OSRM-0D9488?style=flat-square" alt="Maps & Routing" />
    <img src="https://img.shields.io/badge/AIVE-100--pt%20incident%20verification-7C3AED?style=flat-square" alt="AIVE" />
    <img src="https://img.shields.io/badge/safety%20score-0%E2%80%93100%20area%20%26%20route%20risk-2563EB?style=flat-square" alt="Safety Score" />
    <img src="https://img.shields.io/badge/emergency-SOS%20%C2%B7%20Connect%20%C2%B7%20Crash%20Detect-DC2626?style=flat-square" alt="Emergency" />
    <img src="https://img.shields.io/badge/languages-English%20%C2%B7%20Roman%20Urdu%20%C2%B7%20Urdu-4F46E5?style=flat-square" alt="Languages" />
    <img src="https://img.shields.io/badge/version-1.0.1%2B2-334155?style=flat-square" alt="Version 1.0.1+2" />
  </p>
</div>

An AI-powered urban safety and emergency-response platform built with Flutter, Firebase, and on-device TensorFlow Lite. **SafeCity** combines automated multi-model incident verification (**AIVE**), real-time risk heatmaps, hazard-aware safe routing, accelerometer crash detection, and verified **SafeCity Connect** SOS communication into one unified mobile experience.

---

## Core Modules

| Module | Key Capabilities | Stack |
| :--- | :--- | :--- |
| ![AIVE](https://img.shields.io/badge/01-AIVE%20Verification-7C3AED?style=flat-square) | 100-point automated incident verification across 5 categories (`Accident`, `Fire`, `Road Damage`, `Fight`, `Harassment`), 3-layer screen-recapture defense, strike system & **AI Test Lab** | `TFLite` · `MobileNetV2` · `YOLOv8n` |
| ![Safety Score](https://img.shields.io/badge/02-Safety%20Score-2563EB?style=flat-square) | Deterministic `0–100` area scoring (`Safe` / `Moderate` / `Unsafe`) across `1 / 2 / 3 / 5 km` radii with deduplication, time decay & community `Cleared` / `Still There` voting | `Pure Dart` · `Firestore` |
| ![Heatmap](https://img.shields.io/badge/03-Risk%20Heatmap-EA580C?style=flat-square) | Dynamic risk zone clustering (`500 m` clusters, `700 m` scoring radius) with category, time-window & major-incident filters | `Google Maps` · `HeatmapZoneService` |
| ![Safe Route](https://img.shields.io/badge/04-Safe%20Routing-0D9488?style=flat-square) | Multi-provider directions (`Geoapify`, `Google Directions/Routes`, `OSRM`) with hazard avoidance, weighted route scoring (`70% avg + 30% worst`) & dynamic rerouting | `Geoapify` · `Google Maps` · `OSRM` |
| ![Emergency SOS](https://img.shields.io/badge/05-Emergency%20SOS-DC2626?style=flat-square) | One-tap SOS dispatch (SMS + online alerts), Pakistan helplines (`15`, `1122`, `16`, `115`), nearby Police/Hospital/Fire stations & multilingual live SOS chat | `Cloudflare Workers` · `FCM` · `SMS` |
| ![SafeCity Connect](https://img.shields.io/badge/06-SafeCity%20Connect-0284C7?style=flat-square) | `SC-<uid>` identity & QR code exchange, verified contact directory, 1-on-1 chat & 15-minute live location sharing with strict Firestore rules | `Firestore` · `QR` · `Mobile Scanner` |
| ![Crash Detection](https://img.shields.io/badge/07-Crash%20Detection-B91C1C?style=flat-square) | Native ~50 Hz accelerometer monitoring (`Low 4.0g` / `Medium 3.0g` / `High 2.2g`), 60s cooldown & automatic SOS countdown if unresponsive | `Android Sensor` · `EventChannel` |
| ![Alerts & UI](https://img.shields.io/badge/08-Alerts%20%26%20HCI-4F46E5?style=flat-square) | Background Android foreground alert service, Light/Dark/System theme, accessible text scaling & opt-in Analytics / Crashlytics / Performance | `Foreground Service` · `AppAppearance` |

---

## AI Incident Verification Engine (AIVE)

Every user report is evaluated automatically on-device before becoming public (`Verified`) or staying hidden (`Suspicious` / rejected), with per-check transparency and zero admin bottleneck.

<p>
  <img src="https://img.shields.io/badge/Accident-incident__mobilenetv2-DC2626?style=flat-square" alt="Accident" />
  <img src="https://img.shields.io/badge/Fire-incident__mobilenetv2-EA580C?style=flat-square" alt="Fire" />
  <img src="https://img.shields.io/badge/Road%20Damage-incident__mobilenetv2-CA8A04?style=flat-square" alt="Road Damage" />
  <img src="https://img.shields.io/badge/Fight-MobileNetV2%20%2B%20Pose%20%2B%20Pair-7C3AED?style=flat-square" alt="Fight" />
  <img src="https://img.shields.io/badge/Harassment-harassment__mobilenetv2-DB2777?style=flat-square" alt="Harassment" />
</p>

### 100-Point Verification Rubric
| Check | Max Points | Mandatory | How It Evaluates |
| :--- | :---: | :---: | :--- |
| **Photo** | `40` | Yes | On-device TFLite confidence (`round(score × 40)`); Fight combines `incident_mobilenetv2`, `pose_yolov8n` & `fight_pair` |
| **Live Photo (Anti-Screen)** | — | Yes | 3-layer recapture check: `incident_mobilenetv2` screen class + `device_yolov8n` (laptop/TV/phone/keyboard) + `screen_texture` moiré CNN |
| **GPS Location** | `25` | Yes | `≤20m: 25` · `≤50m: 20` · `≤100m: 13` · `>100m: 5`; mock/fake GPS fails immediately (`0` + strike) |
| **Description** | `15` | Yes | Offline `DescriptionMatcher` in **English, Roman Urdu & Urdu** with typo/stemming & negation detection (`15` exact, `11` related) |
| **Freshness (Time)** | `10` | No | Photo capture age (`≤5m: 5`, `≤15m: 3`, older: `1`) + GPS fix age (`≤2m: 5`, `≤10m: 3`, older: `1`) |
| **Nearby Corroboration** | `10` | No | Matching reports by other users within `200 m` & `3 h` (`0: 5 pts`, `1: 8 pts`, `2+: 10 pts`) |
| **Duplicate / Spam** | — | Yes | Rejects same-user duplicate (`≤200 m`, `≤3 h`) or `5+` reports in `60 min` |

- **Decision Threshold**: Passes mandatory checks + `≥ 60/100` (`≥ 80/100` if user has `2+` strikes in 30 days).
- **On-Device Models** (`safecity/assets/models/`): `incident_mobilenetv2.tflite` (`4.33 MB`), `harassment_mobilenetv2.tflite` (`4.57 MB`), `pose_yolov8n.tflite` (`12.74 MB`), `device_yolov8n.tflite` (`12.17 MB`), `fight_pair.tflite` (`4.31 MB`), and `screen_texture.tflite` (`0.45 MB`).

---

## Safety Score & Safe Routing

- **Unified Algorithm (`SafetyScoreService`)**: Powers the Home dashboard, Live Map (`1 km`), Safety Score search (`1–5 km`), Risk Heatmap (`700 m` zones), and Safe Route scoring (`300 m` corridors sampled every `150 m`).
- **Category Weights**: `Fire: 3` · `Accident: 3` · `Fight: 2` · `Harassment: 2` · `Road Damage: 2`, weighted by age decay (`≤1d: 1.0`, `≤7d: 0.7`, `≤30d: 0.4`, `≤90d: 0.2`), distance band, duplicate factor (`1.0×`–`1.5×`), and `0.3×` trust for community-cleared incidents.
- **Route Ranking & Rerouting**: Evaluates candidate routes with `round(0.7 × average + 0.3 × worst)` and dynamically triggers detour alternatives when active hazards intersect the path.

---

## Emergency SOS, Connect & Security

- **SOS & Helplines**: Instant dialer shortcuts (`15` Police, `1122` Rescue, `16` Fire, `115` Edhi), nearby emergency stations, SMS fallback, and email-verified online SOS contacts.
- **SafeCity Connect**: Opt-in directory using high-entropy `SC-<uid>` IDs and QR codes, private blocklists, 1-on-1 chat, and ephemeral `15-minute` live location sharing enforced by Firestore Security Rules.
- **Cloudflare Push & Lookup Worker (`safecity/infra/sos/worker.mjs`)**: Verifies Firebase RS256 ID tokens via Google JWKS, handles rate-limited exact email contact lookup, and dispatches FCM v1 pushes without exposing Firebase Admin keys in the client.
- **Privacy Controls**: Firebase Analytics, Crashlytics, and Performance Monitoring are disabled by default in `AndroidManifest.xml` and activated only with explicit user consent in **Settings**.

---

## Repository Structure

```text
SafeCity-updated/
├── AI/
│   ├── notebooks/                 # Harassment MobileNetV2 training notebook
│   └── scripts/                   # Dataset prep, MobileNetV2 training & evaluation scripts
└── safecity/
    ├── android/                   # Native Android accelerometer channel & background alert service
    ├── assets/
    │   ├── branding/              # Shield, map & skyline brand graphics
    │   ├── icons/                 # Category & emergency station map markers
    │   ├── map_styles/            # Night map JSON styling
    │   └── models/                # 6 quantized/TFLite models + label files
    ├── infra/sos/                 # Firestore rules & Cloudflare Worker for SOS push/email contacts
    ├── lib/
    │   ├── models/                # Incident & notification data models
    │   ├── screens/               # 18 screens (Home, Map, Heatmap, Report, SOS, Connect, AI Test Lab, etc.)
    │   ├── services/              # 43 services (AIVE, TFLite, SafetyScore, Routing, Connect, Crash Detect, etc.)
    │   ├── theme/                 # Light/Dark themes, typography, spacing & appearance preferences
    │   └── widgets/               # 24 reusable UI & accessibility components
    └── test/                      # 29 test suites (135 unit, policy, regression & widget tests)
```

---

## Getting Started

### Prerequisites
- **Flutter** `3.32.2+` & **Dart** `3.8.1+`
- **Android SDK** (`minSdk 26`) for native accelerometer & background alert features
- **Python 3** with TensorFlow (optional, only for `AI/scripts/` model training)

### Run the App
```bash
cd safecity
flutter pub get
flutter run
```

Optional compile-time flags:
```bash
flutter run \
  --dart-define=GEOAPIFY_API_KEY=your_geoapify_key \
  --dart-define=SAFECITY_PUSH=true
```

### Verify Build & Tests
```bash
cd safecity
flutter analyze   # 0 issues found
flutter test      # 135/135 tests passing across 29 suites
```
