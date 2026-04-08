"""
Backend Configuration Template
Copy this to config.py and fill in your credentials
"""

import os

class Config:
    """Application configuration"""
    
    # Flask
    SECRET_KEY = os.getenv('SECRET_KEY', 'change-this-secret-key')
    DEBUG = os.getenv('DEBUG', 'True') == 'True'
    PORT = int(os.getenv('PORT', 5000))
    HOST = os.getenv('HOST', '0.0.0.0')
    
    # Twilio SMS Service
    TWILIO_SID = os.getenv('TWILIO_SID', '')
    TWILIO_TOKEN = os.getenv('TWILIO_TOKEN', '')
    TWILIO_FROM_PHONE = os.getenv('TWILIO_FROM_PHONE', '')
    
    # Google Maps API
    GOOGLE_MAPS_API_KEY = os.getenv('GOOGLE_MAPS_API_KEY', '')
    
    # Firebase
    FIREBASE_CONFIG = os.getenv('FIREBASE_CONFIG', '')
    
    # ML Model
    MODEL_PATH = os.getenv('MODEL_PATH', '../ml_model/saved_models/best_model.h5')
    
    # Database
    DATABASE_URL = os.getenv('DATABASE_URL', 'sqlite:///critical_detection.db')
    
    # CORS
    CORS_ORIGINS = os.getenv('CORS_ORIGINS', '*')
    
    @classmethod
    def get_twilio_configured(cls):
        """Check if Twilio is configured"""
        return all([cls.TWILIO_SID, cls.TWILIO_TOKEN, cls.TWILIO_FROM_PHONE])
    
    @classmethod
    def get_firebase_configured(cls):
        """Check if Firebase is configured"""
        return bool(cls.FIREBASE_CONFIG)

