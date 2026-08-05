# 👶 BaalShravya — Infant Hearing Screening App

<p align="center">
  <img src="https://img.shields.io/badge/Flutter-3.x-02569B?style=for-the-badge&logo=flutter&logoColor=white"/>
  <img src="https://img.shields.io/badge/Node.js-Express-339933?style=for-the-badge&logo=node.js&logoColor=white"/>
  <img src="https://img.shields.io/badge/PostgreSQL-Neon-4169E1?style=for-the-badge&logo=postgresql&logoColor=white"/>
  <img src="https://img.shields.io/badge/ML_Kit-Face_Detection-4285F4?style=for-the-badge&logo=google&logoColor=white"/>
  <img src="https://img.shields.io/badge/Deployed-Railway-0B0D0E?style=for-the-badge&logo=railway&logoColor=white"/>
</p>

<p align="center">
  <b>A full-stack mHealth platform that turns a smartphone into an infant hearing screening device — replacing expensive hospital audiometry equipment for frontline health workers in rural India.</b>
</p>

---

## 🩺 The Problem

**1 in 1000 newborns** in India is born with significant hearing loss. Left undetected, it leads to permanent speech and language delays. But hospital-based screening equipment (OAE/AABR) costs lakhs of rupees and requires trained audiologists — making it virtually inaccessible in rural communities.

**The critical window is the first 3 months of life.** Most Indian infants are diagnosed only at age 2–3 — far too late.

---

## 💡 The Solution

BaalShravya gives **ANMs (Auxiliary Nurse Midwives)** and parents a guided, structured screening workflow on their existing Android phone:

1. **Risk questionnaire** — 11 JCIH-guideline questions → automated PASS/REFER
2. **BOA Screening** — play calibrated sound → camera detects infant response using computer vision
3. **PDF Report** — downloadable, shareable screening report generated on-device
4. **Referral pathway** — REFER cases flagged for OAE/AABR diagnostic follow-up

> No special hardware. No internet required for screening. No audiologist needed.

---

## 🏗️ Architecture

```
┌─────────────────────────────────────────────────────────┐
│                   Flutter App (Android)                  │
│                                                         │
│  ┌──────────┐  ┌──────────────┐  ┌──────────────────┐  │
│  │   Auth   │  │  Questionnaire│  │   BOA Screening  │  │
│  │ Riverpod │  │  + Scoring   │  │ Camera + CV + ML │  │
│  └──────────┘  └──────────────┘  └──────────────────┘  │
│  ┌──────────┐  ┌──────────────┐  ┌──────────────────┐  │
│  │  Infant  │  │   PDF Report │  │    Awareness     │  │
│  │Management│  │  Generation  │  │  EN / ಕನ್ನಡ       │  │
│  └──────────┘  └──────────────┘  └──────────────────┘  │
└──────────────────────┬──────────────────────────────────┘
                       │ REST API (Dio)
┌──────────────────────▼──────────────────────────────────┐
│              Node.js / Express Backend                   │
│                                                         │
│  Auth │ Infants │ Sessions │ Questionnaire │ BOA        │
│  Dashboard │ Awareness │ Geography │ Reports            │
│                                                         │
│  JWT Auth · Role-based Access · Zod Validation          │
└──────────────────────┬──────────────────────────────────┘
                       │
┌──────────────────────▼──────────────────────────────────┐
│           PostgreSQL (Neon) — Cloud Database             │
│                                                         │
│  users · anm · parents · infants · screening_sessions   │
│  questionnaire_responses · answers · boa_screenings     │
│  question_sections · questions · awareness_content      │
└─────────────────────────────────────────────────────────┘

Hosting: Railway (API) · Neon (DB)
```

---

## 🤖 Computer Vision Pipeline — The Core Innovation

The BOA (Behavioral Observation Audiometry) module is the technical heart of the project.

```
Camera Frame (YUV420)
        │
        ▼
┌───────────────────────┐
│  Google ML Kit        │  ← Pre-trained MobileNet-based CNN
│  Face Detection       │    Runs fully on-device, no internet
│  (NV21 format input)  │
└───────────┬───────────┘
            │  Bounding box of largest detected face
            ▼
┌───────────────────────┐
│  Face Crop + Padding  │  ← Isolates infant face region
│  Resize to 48×48      │    Removes background noise
└───────────┬───────────┘
            │
            ▼
┌───────────────────────┐
│  Frame Differencing   │  ← Classical CV algorithm
│  Luminance Δ per pixel│    Per-pixel: 0.299R+0.587G+0.114B
│  Threshold: Δ > 35    │
└───────────┬───────────┘
            │  Motion Score (0.0 → 1.0)
            ▼
┌───────────────────────┐
│  Response Classifier  │
│  ≥35% → Startle       │
│  ≥20% → Head Turn     │
│   ≥5% → Eye Blink     │
│    <5% → No Response  │
└───────────┬───────────┘
            │
            ▼
     ANM Review + Override → Save to DB
```

**Why this approach:**
- Works on any mid-range Android phone — no GPU required
- Fully offline — no cloud inference latency
- Face-crop eliminates false positives from background movement
- Every session collects labeled video data for Phase 2 ML model training

---

## 📱 Features

### For ANMs (Healthcare Workers)
- Register infants with birth history details
- Conduct full screening sessions (questionnaire + BOA)
- View all infants at their health center
- Generate and share PDF reports
- See real-time CV motion score during BOA playback

### For Parents
- Register and track their infants
- View screening history and reports
- Access bilingual hearing health awareness content

### For Admins
- District-level analytics dashboard (donut charts, bar charts)
- Manage awareness content in English and Kannada
- Monitor ANM, parent, and infant counts across districts

---

## 🌐 Bilingual Support — English / ಕನ್ನಡ

The app supports full language switching between English and Kannada:

- Questionnaire questions and section titles stored with `text_kn` / `title_kn` columns
- Awareness content stored with `title_kn` / `body_kn` fields
- ANM sees "ಕನ್ನಡ ಲಭ್ಯವಿಲ್ಲ" badge when Kannada translation is missing
- Admin can add Kannada content via tabbed form in the app

---

## 🛠️ Tech Stack

| Layer | Technology |
|---|---|
| Mobile Frontend | Flutter 3.x, Dart |
| State Management | Riverpod (Notifier + FutureProvider pattern) |
| Navigation | GoRouter |
| HTTP Client | Dio |
| Camera & CV | camera package + Google ML Kit Face Detection |
| Audio | audioplayers (WAV tone generation from scratch) |
| PDF | pdf + printing + share_plus |
| Backend | Node.js, Express (ES Modules) |
| Auth | JWT + bcrypt |
| Validation | Zod |
| Database | PostgreSQL (Neon serverless) |
| ORM | Raw SQL with pg pool |
| Deployment | Railway (API), Neon (DB) |
| Localisation | Flutter Gen l10n (ARB files) |

---

## 📂 Project Structure

```
baalshravya_app/                    baalshravya-api/
├── lib/                            ├── src/
│   ├── core/                       │   ├── modules/
│   │   ├── constants/              │   │   ├── auth/
│   │   ├── network/                │   │   ├── infants/
│   │   ├── providers/              │   │   ├── screening/
│   │   └── theme/                  │   │   ├── boa/
│   ├── features/                   │   │   ├── questionnaire/
│   │   ├── auth/                   │   │   ├── dashboard/
│   │   ├── infant/                 │   │   ├── awareness/
│   │   ├── screening/              │   │   └── geography/
│   │   ├── questionnaire/          │   ├── middlewares/
│   │   ├── boa/                    │   │   ├── auth.middleware.js
│   │   │   └── utils/              │   │   ├── role.middleware.js
│   │   │       ├── tone_generator  │   │   └── validate.middleware.js
│   │   │       └── motion_detector │   ├── config/
│   │   ├── awareness/              │   └── db/
│   │   ├── home/                   │       ├── migrations/
│   │   └── dashboard/              │       └── seeds/
│   ├── shared/widgets/             └── app.js
│   └── l10n/
```

---

## 🗄️ Database Schema (Key Tables)

```sql
users              → id, name, phone, role (admin/anm/parent)
anm                → id, user_id, health_center_id, employee_id
parents            → id, user_id, relationship
infants            → id, parent_id, name, date_of_birth, gender, birth_weight_kg
screening_sessions → id, infant_id, anm_id, status, outcome, referral_type
questionnaire_responses → id, session_id, total_yes_count, outcome
questions          → id, section_id, text, text_kn, order_index
boa_screenings     → id, session_id, boa_outcome, stimulus_results (JSONB)
awareness_content  → id, title, title_kn, body, body_kn, image_url
districts          → id, name, state
health_centers     → id, district_id, name
```

---

## 🚀 Getting Started

### Backend

```bash
git clone https://github.com/Abhinav-Angadi/baalshravya-api
cd baalshravya-api
npm install

# create .env
DATABASE_URL=your_neon_connection_string
JWT_SECRET=your_jwt_secret
PORT=5000

# run migrations
node src/db/migrations/run.js

# seed questions
node src/db/seeds/seed_questions.js

# start server
npm run dev
```

### Flutter App

```bash
git clone https://github.com/Abhinav-Angadi/baalshravya-app
cd baalshravya_app

# update API base URL in lib/core/network/api_client.dart

flutter pub get
flutter run
```

### Android Permissions Required

```xml
<uses-permission android:name="android.permission.CAMERA"/>
<uses-permission android:name="android.permission.RECORD_AUDIO"/>
```

---

## 📊 Screening Flow

```
Login (ANM)
    │
    ▼
Register / Select Infant
    │
    ▼
Start Screening Session
    │
    ├──▶ Questionnaire (11 questions, 3 sections)
    │         │
    │         ▼
    │    PASS / REFER (any YES = REFER)
    │
    └──▶ BOA Screening (4 stimuli: 500/1000/2000/4000 Hz @ 65dB)
              │
              ▼
         CV detects response → ANM confirms
              │
              ▼
         PASS / REFER
              │
    ──────────┘
    ▼
Complete Session → Select Final Outcome
    │
    ▼
Generate PDF Report → Download / Share / Print
    │
    ▼
If REFER → Refer for OAE / AABR Diagnosis
```

---

## 🔮 Roadmap

| Phase | Status | Description |
|---|---|---|
| Phase 1 | ✅ Complete | Risk questionnaire + CV-assisted BOA + Reports |
| Phase 2 | 🔄 Planned | Cloudinary video upload for ML training dataset collection |
| Phase 3 | 🔄 Planned | CNN/LSTM model trained on collected video + labels replaces threshold classifier |

---

## 👨‍💻 Author

**Abhinav Angadi**
B.E. Computer Science Engineering — KLE Technological University

[![LinkedIn](https://img.shields.io/badge/LinkedIn-Abhinav_Angadi-0077B5?style=flat&logo=linkedin)](https://www.linkedin.com/in/abhinav-angadi)
[![GitHub](https://img.shields.io/badge/GitHub-Abhinav--Angadi-181717?style=flat&logo=github)](https://github.com/Abhinav-Angadi)

---

<p align="center">
  Built with ❤️ to make infant hearing screening accessible to every child in India.
</p>
