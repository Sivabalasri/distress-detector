# Backend Documentation

## File Descriptions

### `app.py`
Main Flask application server. Handles all API endpoints including audio processing, emergency alerts, user management, and history. Integrates Firebase authentication, ML model inference, and email notifications. Contains routes for real-time monitoring, emergency verification, and contact management.

### `firebase_service.py`
Manages all Firebase operations including Firestore database interactions, user authentication, emergency incident logging, and contact management. Handles Firebase Admin SDK initialization, ID token verification, and provides methods for creating/retrieving emergency incidents and user settings.

### `ml_service.py`
Machine learning service for audio classification. Loads the trained TensorFlow model, processes audio data, and performs distress detection inference. Converts audio to mel spectrograms and returns classification results with confidence scores for emergency detection.

### `notification_service.py`
Handles emergency notification dispatch through multiple channels. Manages email sending via SMTP (Brevo), SMS/call alerts via Twilio, and composes emergency messages with location data and Google Maps links. Provides graceful fallback when services are not configured.

### `config.py`
Application configuration settings. Contains environment variables for Flask, Firebase credentials, SMTP settings, Twilio API keys, ML model paths, and emergency verification timeouts. Loads configuration from `.env` file.

### `config_template.py`
Template for configuration setup. Shows required environment variables and their structure. Used as a reference for setting up `.env` file with necessary API keys and service credentials.

## Starting Backend (Windows)

1. **Activate virtual environment:**
   ```cmd
   venv_audiodec\Scripts\activate
   ```

2. **Install dependencies (first time only):**
   ```cmd
   pip install -r requirements.txt
   ```

3. **Set environment variables in `.env` file:**
   ```
   FLASK_ENV=development
   SECRET_KEY=your-secret-key
   FIREBASE_CREDENTIALS=path-to-firebase-json
   SMTP_SERVER=smtp-relay.brevo.com
   SMTP_USERNAME=your-email
   SMTP_PASSWORD=your-password
   ```

4. **Start server:**
   ```cmd
   cd backend
   python app.py
   ```

Server runs on `http://localhost:5000`

