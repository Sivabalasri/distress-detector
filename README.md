# distress-detector

# 🚨 Smart Distress Monitor

AI-powered critical situation detection using real-time audio analysis. Automatically detects distress signals and alerts emergency contacts.

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Python 3.8+](https://img.shields.io/badge/python-3.8+-blue.svg)](https://www.python.org/downloads/)
[![Flutter](https://img.shields.io/badge/Flutter-3.0+-02569B.svg)](https://flutter.dev/)

## ✨ Features

- 🎤 **Real-time Audio Monitoring** - Continuous background audio analysis
- 🤖 **ML-Powered Detection** - CNN+LSTM model trained on 10,000+ real audio samples
- 🚨 **Emergency Panic Button** - Manual emergency alert with one tap
- 📍 **Location Tracking** - Automatic GPS location sharing in emergencies
- 💬 **SMS Notifications** - Twilio integration for instant emergency alerts
- ⚙️ **Customizable Settings** - Adjustable sensitivity and emergency contacts
- 📊 **Detection History** - Track and review past alerts

## 🛠️ Tech Stack

| Component | Technologies |
|-----------|-------------|
| **Frontend** | Flutter, Dart, Provider |
| **Backend** | Flask, Socket.IO, Firebase |
| **ML** | TensorFlow, Keras, Librosa |
| **Datasets** | UrbanSound8K, ESC-50 |

## 🚀 Quick Start

### Prerequisites
- Python 3.8+
- Flutter SDK 3.0+
- Virtual environment (recommended)

### 1️⃣ Clone Repository

```bash
git clone https://github.com/kajee27/smart-distress-monitor.git
cd smart-distress-monitor
```

### 2️⃣ Backend Setup

#### macOS/Linux
```bash
# Create virtual environment
python3 -m venv venv_audiodec
source venv_audiodec/bin/activate

# Install dependencies
cd backend
pip install -r requirements.txt

# Configure environment
cp config_template.py config.py
# Edit config.py with your API keys

# Run server
python app.py
```

#### Windows
```cmd
# Create virtual environment
python -m venv venv_audiodec
venv_audiodec\Scripts\activate

# Install dependencies
cd backend
pip install -r requirements.txt

# Configure environment
copy config_template.py config.py
# Edit config.py with your API keys

# Run server
python app.py
```

**Backend will run on:** `http://localhost:5000`

### 3️⃣ Flutter App Setup

#### macOS/Linux
```bash
cd mobile_app

# Install dependencies
flutter pub get

# Run on Chrome (for testing)
flutter run -d chrome

# Run on mobile device
flutter run
```

#### Windows
```cmd
cd mobile_app

# Install dependencies
flutter pub get

# Run on Chrome (for testing)
flutter run -d chrome

# Run on mobile device
flutter run
```

### 4️⃣ Train ML Model (Optional)

#### macOS/Linux
```bash
cd ml_model

# Install ML dependencies
pip install tensorflow librosa numpy pandas scikit-learn

# Download datasets (automatic via kagglehub)
python download_real_datasets.py

# Prepare combined dataset
python prepare_combined_dataset.py

# Train model
python train_combined_model.py --epochs 50 --batch_size 32
```

#### Windows
```cmd
cd ml_model

# Install ML dependencies
pip install tensorflow librosa numpy pandas scikit-learn

# Download datasets (automatic via kagglehub)
python download_real_datasets.py

# Prepare combined dataset
python prepare_combined_dataset.py

# Train model
python train_combined_model.py --epochs 50 --batch_size 32
```

## 📂 Project Structure

```
smart-distress-monitor/
├── backend/              # Flask API server
│   ├── app.py           # Main server
│   ├── ml_service.py    # ML inference
│   └── config.py        # Configuration
├── mobile_app/          # Flutter application
│   ├── lib/
│   │   ├── screens/     # UI screens
│   │   ├── services/    # API services
│   │   └── providers/   # State management
├── ml_model/            # ML training pipeline
│   ├── train_combined_model.py
│   ├── distress_detector.py
│   └── saved_models/    # Trained models
└── docs/                # Documentation
```

## 🎯 API Endpoints

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/health` | GET | Server health check |
| `/api/audio/process` | POST | Process audio for detection |
| `/api/emergency/send-alert` | POST | Send emergency alerts |
| `/api/emergency/contacts` | GET/POST | Manage contacts |
| `/api/realtime/start` | POST | Start monitoring |
| `/api/realtime/stop` | POST | Stop monitoring |

## 📊 Model Performance

- **Training Dataset**: UrbanSound8K + ESC-50 (~10,000 samples)
- **Architecture**: CNN + LSTM
- **Accuracy**: ~85-90%
- **Inference Time**: <100ms per audio chunk
- **Model Size**: ~5MB (TFLite)

## 🔐 Configuration

### Backend Configuration (`backend/config.py`)
```python
# Twilio SMS
TWILIO_ACCOUNT_SID = 'your_account_sid'
TWILIO_AUTH_TOKEN = 'your_auth_token'
TWILIO_PHONE_NUMBER = 'your_twilio_number'

# Firebase
FIREBASE_CREDENTIALS = 'path/to/firebase-credentials.json'
```

### Flutter Configuration (`mobile_app/lib/services/network_service.dart`)
```dart
static const String baseUrl = 'http://localhost:5000/api';
```

## 🧪 Testing

### Backend Tests
```bash
cd backend
python -m pytest tests/
```

### Flutter Tests
```bash
cd mobile_app
flutter test
```



## 🎓 Use Cases

- Personal safety monitoring
- Elderly care and fall detection
- Child safety monitoring
- Home security systems
- Emergency response systems


## ⚠️ Disclaimer

This application is intended as a supplementary safety tool and should not replace professional emergency services or security systems. Always call local emergency services (911, 112, etc.) in case of real emergencies.

## 📄 License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.


