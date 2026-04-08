"""
Configuration settings for the Critical Situation Detection App
"""

import os
from dotenv import load_dotenv

# Load environment variables
load_dotenv()

class Config:
    """Base configuration"""
    
    # Server settings
    SECRET_KEY = os.getenv('SECRET_KEY', 'critical-detection-key-2024')
    DEBUG = os.getenv('DEBUG', 'false').lower() == 'true'
    PORT = int(os.getenv('PORT', 5000))
    
    # Database settings
    DATABASE_URL = os.getenv('DATABASE_URL', 'sqlite:///app.db')
    
    # Firebase configuration
    FIREBASE_CONFIG = os.getenv('FIREBASE_CONFIG', '')
    FIREBASE_CREDENTIALS = os.getenv('FIREBASE_CREDENTIALS', '')
    
    # Twilio settings
    TWILIO_SID = os.getenv('TWILIO_SID', '')
    TWILIO_TOKEN = os.getenv('TWILIO_TOKEN', '')
    TWILIO_FROM_PHONE = os.getenv('TWILIO_FROM_PHONE', '')
    
    # Google Services
    GOOGLE_MAPS_API_KEY = os.getenv('GOOGLE_MAPS_API_KEY', '')
    GOOGLE_CLOUD_STORAGE_BUCKET = os.getenv('GOOGLE_CLOUD_STORAGE_BUCKET', '')
    
    # Emergency settings
    DEFAULT_DETECTION_THRESHOLD = float(os.getenv('DEFAULT_DETECTION_THRESHOLD', 0.7))  # 70% default to reduce false positives
    EMERGENCY_CALL_NUMBER = os.getenv('EMERGENCY_CALL_NUMBER', '911')
    AUTO_BACKUP_AUDIO = os.getenv('AUTO_BACKUP_AUDIO', 'true').lower() == 'true'
    
    # ML Model settings
    MODEL_PATH = os.getenv('MODEL_PATH', 'models/distress_detector.h5')
    AUDIO_CHUNK_DURATION = float(os.getenv('AUDIO_CHUNK_DURATION', 3.0))
    SAMPLE_RATE = int(os.getenv('SAMPLE_RATE', 22050))
    
    # Storage settings
    MAX_RECORDING_DURATION = int(os.getenv('MAX_RECORDING_DURATION', 300))  # 5 minutes
    RECORDING_DIR = os.getenv('RECORDING_DIR', 'recordings')
    MAX_FILE_SIZE = int(os.getenv('MAX_FILE_SIZE', 10485760))  # 10MB
    
    # Security settings
    JWT_SECRET_KEY = os.getenv('JWT_SECRET_KEY', 'jwt-secret-key')
    JWT_ALGORITHM = 'HS256'
    JWT_ACCESS_TOKEN_EXPIRES = int(os.getenv('JWT_ACCESS_TOKEN_EXPIRES', 3600))  # 1 hour
    
    # Notification settings
    NOTIFICATION_TIMEOUT = int(os.getenv('NOTIFICATION_TIMEOUT', 30))  # seconds
    MAX_NOTIFICATION_RETRIES = int(os.getenv('MAX_NOTIFICATION_RETRIES', 3))
    
    # Live location tracking settings
    LIVE_TRACKING_ENABLED = os.getenv('LIVE_TRACKING_ENABLED', 'true').lower() == 'true'
    LIVE_TRACKING_INTERVAL_SECONDS = int(os.getenv('LIVE_TRACKING_INTERVAL_SECONDS', 10))  # Update every 10 seconds
    LIVE_TRACKING_MAX_DURATION_MINUTES = int(os.getenv('LIVE_TRACKING_MAX_DURATION_MINUTES', 30))  # Auto-stop after 30 min
    LIVE_TRACKING_LINK_EXPIRY_HOURS = int(os.getenv('LIVE_TRACKING_LINK_EXPIRY_HOURS', 24))  # Links expire after 24 hours
    LIVE_TRACKING_MAX_HISTORY_POINTS = int(os.getenv('LIVE_TRACKING_MAX_HISTORY_POINTS', 1000))  # Max location points to store

class DevelopmentConfig(Config):
    """Development configuration"""
    
    DEBUG = True
    DATABASE_URL = 'sqlite:///dev_app.db'
    
class ProductionConfig(Config):
    """Production configuration"""
    
    DEBUG = False
    DATABASE_URL = os.getenv('DATABASE_URL', 'sqlite:///prod_app.db')

class TestingConfig(Config):
    """Testing configuration"""
    
    DEBUG = True
    TESTING = True
    DATABASE_URL = 'sqlite:///:memory:'
    
    # Disable external services for testing
    TWILIO_SID = ''
    GOOGLE_MAPS_API_KEY = ''

# Environment configuration mapping
config_map = {
    'development': DevelopmentConfig,
    'production': ProductionConfig,
    'testing': TestingConfig
}

def get_config(env: str = None):
    """Get configuration for the specified environment"""
    if not env:
        env = os.getenv('FLASK_ENV', 'development')
    
    return config_map.get(env, DevelopmentConfig)


