"""
Firebase integration service for Critical Situation Detection App
Handles authentication, database operations, and cloud storage
"""

import os
import json
import logging
import re
from datetime import datetime, timezone
from typing import Dict, List, Optional, Any, Tuple
from uuid import uuid4

import bcrypt

try:
    import firebase_admin
    from firebase_admin import credentials, firestore, storage, auth as fb_auth
    from firebase_admin.firestore import FieldFilter
except ImportError:
    logging.warning("Firebase Admin SDK not installed. Install with: pip install firebase-admin")
    firebase_admin = None

logger = logging.getLogger(__name__)

def mask_email(email: str) -> str:
    """
    Mask email address for privacy in Firebase storage.
    Example: user@example.com -> u***@e***.com
    
    Args:
        email: Email address to mask
        
    Returns:
        str: Masked email address
    """
    if not email or '@' not in email:
        return email
    
    try:
        local_part, domain = email.split('@', 1)
        
        # Mask local part: keep first character, mask rest
        if len(local_part) > 1:
            masked_local = local_part[0] + '*' * min(len(local_part) - 1, 3)
        else:
            masked_local = local_part
        
        # Mask domain: keep first character of domain name, mask rest
        if '.' in domain:
            domain_name, tld = domain.rsplit('.', 1)
            if len(domain_name) > 1:
                masked_domain = domain_name[0] + '*' * min(len(domain_name) - 1, 3) + '.' + tld
            else:
                masked_domain = domain_name + '.' + tld
        else:
            if len(domain) > 1:
                masked_domain = domain[0] + '*' * min(len(domain) - 1, 3)
            else:
                masked_domain = domain
        
        return f"{masked_local}@{masked_domain}"
    except Exception as e:
        logger.warning(f"Failed to mask email {email}: {e}")
        return email

def unmask_email_for_sending(masked_email: str, original_email: str = None) -> str:
    """
    For sending emails, we need the original email.
    This function returns the original email if provided, otherwise returns masked.
    
    In production, you might want to store original emails encrypted separately.
    For now, we'll store both masked (for display) and original (for sending).
    """
    return original_email if original_email else masked_email

class FirebaseService:
    """
    Firebase service for handling database operations, authentication,
    and cloud storage for the Critical Situation Detection App
    """
    
    def __init__(self):
        self.initialized = False
        self.db = None
        self.bucket = None
        self.auth = None

    def _ensure_user_document(self, user_id: str) -> Tuple[Any, Dict]:
        """
        Ensure a user document exists and return reference and data
        """
        if not self.initialized and not self.initialize():
            raise RuntimeError("Firebase service not initialized")

        doc_ref = self.db.collection('users').document(user_id)
        doc = doc_ref.get()

        if not doc.exists:
            now = datetime.now(timezone.utc)
            doc_ref.set({
                'created_at': now,
                'updated_at': now,
                'email': None,
                'phone': None,
                'emergency_contacts': [],
                'settings': {
                    'detection_threshold': 0.7,  # Default 0.7 (70%) to reduce false positives
                    'auto_report': True,
                    'notify_contacts': True,
                    'voice_activation': True,
                    'emergency_number': '911',
                },
                'is_active': True,
            })
            doc = doc_ref.get()

        return doc_ref, doc.to_dict()

    def _build_credentials_from_env(self) -> Optional[Dict[str, Any]]:
        """
        Build Firebase credentials dictionary from environment variables
        """
        required_keys = {
            'type': os.getenv('FIREBASE_TYPE'),
            'project_id': os.getenv('FIREBASE_PROJECT_ID'),
            'private_key_id': os.getenv('FIREBASE_PRIVATE_KEY_ID'),
            'private_key': os.getenv('FIREBASE_PRIVATE_KEY'),
            'client_email': os.getenv('FIREBASE_CLIENT_EMAIL'),
            'client_id': os.getenv('FIREBASE_CLIENT_ID'),
            'auth_uri': os.getenv('FIREBASE_AUTH_URI'),
            'token_uri': os.getenv('FIREBASE_TOKEN_URI'),
            'auth_provider_x509_cert_url': os.getenv('FIREBASE_AUTH_PROVIDER_X509_CERT_URL'),
            'client_x509_cert_url': os.getenv('FIREBASE_CLIENT_X509_CERT_URL'),
        }

        # Optional field (recent Firebase projects include this)
        universe_domain = os.getenv('FIREBASE_UNIVERSE_DOMAIN')
        if universe_domain:
            required_keys['universe_domain'] = universe_domain

        # Return None if any required field is missing
        if not all(required_keys.values()):
            return None

        private_key = required_keys['private_key'] or ''
        private_key = private_key.strip().strip('"').replace('\\n', '\n')
        required_keys['private_key'] = private_key
        return required_keys

    def initialize(self, credentials_path: str = None, config_json: str = None) -> bool:
        """
        Initialize Firebase Admin SDK
        
        Args:
            credentials_path: Path to Firebase service account credentials
            config_json: Firebase configuration JSON string
            
        Returns:
            bool: True if initialized successfully
        """
        if not firebase_admin:
            logger.error("Firebase Admin SDK not available")
            return False
            
        try:
            if self.initialized and firebase_admin._apps:
                return True

            if not firebase_admin._apps:
                # Initialize Firebase Admin SDK
                env_credentials = self._build_credentials_from_env()

                if credentials_path:
                    cred = credentials.Certificate(credentials_path)
                elif config_json:
                    config = json.loads(config_json)
                    cred = credentials.Certificate(config)
                elif env_credentials:
                    cred = credentials.Certificate(env_credentials)
                else:
                    # Try environment variable or default path
                    fallback_credentials = os.getenv('FIREBASE_CREDENTIALS')
                    if fallback_credentials:
                        try:
                            if os.path.isfile(fallback_credentials):
                                cred = credentials.Certificate(fallback_credentials)
                            else:
                                config = json.loads(fallback_credentials)
                                cred = credentials.Certificate(config)
                        except Exception as cred_error:
                            logger.error(f"Invalid FIREBASE_CREDENTIALS value: {cred_error}")
                            return False
                    else:
                        logger.error("Firebase credentials not provided. Set FIREBASE_* env vars or FIREBASE_CREDENTIALS.")
                        return False
                
                firebase_admin.initialize_app(cred)
            
            # Initialize Firestore
            self.db = firestore.client()
            self.auth = fb_auth
            
            # Initialize Cloud Storage (optional)
            try:
                self.bucket = storage.bucket()
                logger.info("Firebase Cloud Storage initialized")
            except Exception as e:
                logger.warning(f"Firebase Cloud Storage not available: {e}")
                self.bucket = None
            
            self.initialized = True
            logger.info("Firebase service initialized successfully")
            return True
            
        except Exception as e:
            logger.error(f"Failed to initialize Firebase service: {e}")
            return False

    def verify_id_token(self, id_token: str) -> Optional[Dict[str, Any]]:
        """
        Verify a Firebase ID token and return auth info {uid, email}
        """
        try:
            if not self.initialized:
                if not self.initialize():
                    return None
            decoded = self.auth.verify_id_token(id_token)
            return {
                'uid': decoded.get('uid'),
                'email': decoded.get('email'),
                'auth_time': decoded.get('auth_time'),
                'provider_id': (decoded.get('firebase') or {}).get('sign_in_provider'),
            }
        except Exception as e:
            logger.error(f"Failed to verify ID token: {e}")
            return None
    
    # User management methods
    def create_user(self, user_data: Dict) -> Optional[str]:
        """
        Create a new user in the database
        
        Args:
            user_data: User information dictionary
            
        Returns:
            str: User ID if successful, None otherwise
        """
        try:
            if not self.initialized:
                logger.error("Firebase not initialized")
                return None
            
            # Prepare user document
            doc_data = {
                'email': user_data.get('email'),
                'name': user_data.get('name'),
                'phone': user_data.get('phone'),
                'created_at': datetime.now(timezone.utc),
                'updated_at': datetime.now(timezone.utc),
                'emergency_contacts': [],
                'settings': {
                    'detection_threshold': 0.7,  # Default 0.7 (70%) to reduce false positives
                    'auto_emergency_call': True,
                    'location_sharing': True,
                    'notification_enabled': True
                },
                'is_active': True
            }
            
            # Add to Firestore
            user_id = user_data.get('id') or str(uuid4())
            doc_ref = self.db.collection('users').document(user_id)
            doc_ref.set(doc_data)
            
            logger.info(f"User created successfully: {user_id}")
            return user_id
            
        except Exception as e:
            logger.error(f"Failed to create user: {e}")
            return None
    
    def get_user(self, user_id: str) -> Optional[Dict]:
        """
        Get user information by ID
        
        Args:
            user_id: User identifier
            
        Returns:
            dict: User data or None if not found
        """
        try:
            if not self.initialized:
                return None
            
            doc_ref, doc = self._ensure_user_document(user_id)
            doc['id'] = user_id
            return doc
            
        except Exception as e:
            logger.error(f"Failed to get user: {e}")
            return None
    
    def update_user(self, user_id: str, updates: Dict) -> bool:
        """
        Update user information
        
        Args:
            user_id: User identifier
            updates: Dictionary of fields to update
            
        Returns:
            bool: True if successful
        """
        try:
            if not self.initialized:
                return False
            
            doc_ref, doc = self._ensure_user_document(user_id)
            doc.update(updates)
            doc['updated_at'] = datetime.now(timezone.utc)
            doc_ref.update(doc)
            
            logger.info(f"User updated successfully: {user_id}")
            return True
            
        except Exception as e:
            logger.error(f"Failed to update user: {e}")
            return False
    
    # Emergency incident management
    def create_emergency_incident(self, incident_data: Dict) -> Optional[str]:
        """
        Create emergency incident record
        
        Args:
            incident_data: Incident information
            
        Returns:
            str: Incident ID if successful
        """
        try:
            if not self.initialized:
                return None
            
            doc_data = {
                'user_id': incident_data.get('user_id'),
                'type': incident_data.get('type', 'audio_detection'),
                'severity': incident_data.get('severity', 'unknown'),
                'timestamp': datetime.now(timezone.utc),
                'location': incident_data.get('location', {}),
                'audio_data': {
                    'recording_url': incident_data.get('audio_recording_url'),
                    'classification': incident_data.get('audio_classification'),
                    'confidence': incident_data.get('audio_confidence', 0.0)
                },
                'status': incident_data.get('status', 'pending_verification'),
                'response_sent': False,
                'emergency_services_notified': False,
                'resolved_at': None,
                'verification_deadline': incident_data.get('verification_deadline'),
                'created_at': datetime.now(timezone.utc)
            }
            
            doc_ref = self.db.collection('emergencies').add(doc_data)
            incident_id = doc_ref[1].id
            
            logger.info(f"Emergency incident created: {incident_id}")
            return incident_id
            
        except Exception as e:
            logger.error(f"Failed to create emergency incident: {e}")
            return None
    
    def update_incident_status(self, incident_id: str, status: str, updates: Optional[Dict[str, Any]] = None) -> bool:
        """
        Update emergency incident status
        
        Args:
            incident_id: Incident identifier
            status: New status (detected, processing, resolved, etc.)
            
        Returns:
            bool: True if successful
        """
        try:
            if not self.initialized:
                return False
            
            update_payload = {
                'status': status,
                'updated_at': datetime.now(timezone.utc)
            }
            
            if status == 'resolved':
                update_payload['resolved_at'] = datetime.now(timezone.utc)

            if updates:
                update_payload.update(updates)
            
            doc_ref = self.db.collection('emergencies').document(incident_id)
            doc_ref.update(update_payload)
            
            logger.info(f"Incident status updated: {incident_id} -> {status}")
            return True
            
        except Exception as e:
            logger.error(f"Failed to update incident status: {e}")
            return False
    
    def get_user_incidents(self, user_id: str, limit: int = 50) -> List[Dict]:
        """
        Get emergency incidents for a user
        
        Args:
            user_id: User identifier
            limit: Maximum number of incidents to return
            
        Returns:
            list: List of incident dictionaries
        """
        try:
            if not self.initialized:
                return []
            
            query = (self.db.collection('emergencies')
                    .where(filter=FieldFilter('user_id', '==', user_id))
                    .order_by('created_at', direction=firestore.Query.DESCENDING)
                    .limit(limit))
            
            incidents = []
            for doc in query.stream():
                data = doc.to_dict()
                data['id'] = doc.id
                incidents.append(data)
            
            logger.info(f"Retrieved {len(incidents)} incidents for user {user_id}")
            return incidents
            
        except Exception as e:
            logger.error(f"Failed to get user incidents: {e}")
            return []

    def get_user_settings(self, user_id: str) -> Dict[str, Any]:
        """
        Retrieve user settings
        """
        try:
            doc_ref, doc = self._ensure_user_document(user_id)
            settings = doc.get('settings') or {}
            settings.setdefault('detection_threshold', 0.7)  # Default 0.7 (70%) to reduce false positives
            settings.setdefault('auto_report', True)
            settings.setdefault('notify_contacts', True)
            settings.setdefault('voice_activation', True)
            settings.setdefault('emergency_number', '911')
            settings['has_emergency_pin'] = bool(settings.get('emergency_pin_hash'))
            # Do not expose hash
            settings.pop('emergency_pin_hash', None)
            return settings
        except Exception as e:
            logger.error(f"Failed to get user settings: {e}")
            return {}

    def update_user_settings(self, user_id: str, updates: Dict[str, Any]) -> bool:
        """
        Update user settings
        """
        try:
            doc_ref, doc = self._ensure_user_document(user_id)
            current_settings = doc.get('settings') or {}
            current_settings.update(updates)
            current_settings['updated_at'] = datetime.now(timezone.utc)

            doc_ref.update({
                'settings': current_settings,
                'updated_at': datetime.now(timezone.utc),
            })
            logger.info(f"Settings updated for user {user_id}")
            return True
        except Exception as e:
            logger.error(f"Failed to update user settings: {e}")
            return False

    def set_emergency_pin(self, user_id: str, new_pin: str) -> bool:
        """
        Set or update emergency PIN (stored as bcrypt hash)
        """
        try:
            if not new_pin or len(new_pin) != 4 or not new_pin.isdigit():
                raise ValueError("PIN must be a 4-digit code")

            pin_hash = bcrypt.hashpw(new_pin.encode('utf-8'), bcrypt.gensalt()).decode('utf-8')
            success = self.update_user_settings(user_id, {
                'emergency_pin_hash': pin_hash,
                'pin_updated_at': datetime.now(timezone.utc),
            })
            return success
        except Exception as e:
            logger.error(f"Failed to set emergency pin: {e}")
            return False

    def verify_emergency_pin(self, user_id: str, pin_code: str) -> bool:
        """
        Verify emergency PIN for user
        """
        try:
            doc_ref, doc = self._ensure_user_document(user_id)
            settings = doc.get('settings') or {}
            pin_hash = settings.get('emergency_pin_hash')
            if not pin_hash:
                return False
            return bcrypt.checkpw(pin_code.encode('utf-8'), pin_hash.encode('utf-8'))
        except Exception as e:
            logger.error(f"Failed to verify emergency pin: {e}")
            return False

    def get_emergency_contacts(self, user_id: str, include_original_email: bool = False) -> List[Dict[str, Any]]:
        """
        Retrieve emergency contacts for user
        
        Args:
            user_id: User identifier
            include_original_email: If True, returns original email for sending alerts.
                                   If False, returns masked email for display/privacy (default)
        
        Returns:
            list: List of contact dictionaries
        """
        try:
            _, doc = self._ensure_user_document(user_id)
            contacts = doc.get('emergency_contacts') or []
            
            # Process contacts based on include_original_email flag
            processed_contacts = []
            for contact in contacts:
                processed_contact = contact.copy()
                
                # For sending emails, use original email if available
                if include_original_email and 'email_original' in processed_contact:
                    processed_contact['email'] = processed_contact.get('email_original')
                    # Remove original email from response for security
                    processed_contact.pop('email_original', None)
                # For display, keep masked email and remove original
                else:
                    # Remove original email from response (only keep masked)
                    processed_contact.pop('email_original', None)
                
                processed_contacts.append(processed_contact)
            
            return processed_contacts
        except Exception as e:
            logger.error(f"Failed to get emergency contacts: {e}")
            return []

    def save_emergency_contacts(self, user_id: str, contacts: List[Dict[str, Any]]) -> bool:
        """
        Replace emergency contacts list
        Masks email addresses before saving to Firebase for privacy
        """
        try:
            doc_ref, _ = self._ensure_user_document(user_id)
            now = datetime.now(timezone.utc)
            
            # Mask emails before saving to Firebase
            masked_contacts = []
            for contact in contacts:
                masked_contact = contact.copy()
                original_email = contact.get('email') or contact.get('email_original')
                
                if original_email:
                    # Mask email for storage, but keep original for sending
                    masked_contact['email'] = mask_email(original_email)
                    masked_contact['email_original'] = original_email  # Keep original for email sending
                
                masked_contacts.append(masked_contact)
            
            doc_ref.update({
                'emergency_contacts': masked_contacts,
                'updated_at': now,
            })
            return True
        except Exception as e:
            logger.error(f"Failed to save emergency contacts: {e}")
            return False
    
    
    # Emergency contacts management
    def add_emergency_contact(self, user_id: str, contact_data: Dict) -> Optional[str]:
        """
        Add emergency contact for a user
        
        Args:
            user_id: User identifier
            contact_data: Contact information
            
        Returns:
            bool: True if successful
        """
        try:
            doc_ref, doc = self._ensure_user_document(user_id)
            contacts = doc.get('emergency_contacts') or []

            contact_id = contact_data.get('id') or str(uuid4())
            original_email = contact_data.get('email')
            # Mask email for storage in Firebase (privacy)
            masked_email = mask_email(original_email) if original_email else None
            
            contact_doc = {
                'id': contact_id,
                'name': contact_data.get('name'),
                'phone': contact_data.get('phone'),
                'email': masked_email,  # Store masked email for privacy
                'email_original': original_email,  # Store original for sending emails (keep for functionality)
                'relationship': contact_data.get('relationship'),
                'priority': contact_data.get('priority', 1),
                'created_at': datetime.now(timezone.utc),
            }

            # Remove existing contact with same id (if updating)
            contacts = [c for c in contacts if c.get('id') != contact_id]
            contacts.append(contact_doc)

            doc_ref.update({
                'emergency_contacts': contacts,
                'updated_at': datetime.now(timezone.utc)
            })
            
            logger.info(f"Emergency contact added for user {user_id}")
            return contact_id
            
        except Exception as e:
            logger.error(f"Failed to add emergency contact: {e}")
            return None
    
    # Audio recording management
    def upload_audio_recording(self, user_id: str, incident_id: str,
                              file_path: str, recording_type: str = 'emergency') -> Optional[str]:
        """
        Upload audio recording to Firebase Storage
        
        Args:
            user_id: User identifier
            incident_id: Incident identifier
            file_path: Local file path
            recording_type: Type of recording
            
        Returns:
            str: Download URL if successful
        """
        try:
            if not self.bucket:
                logger.error("Firebase Storage not available")
                return None
            
            blob_name = f"emergency_recordings/{user_id}/{incident_id}/{recording_type}.wav"
            blob = self.bucket.blob(blob_name)
            
            # Upload file
            blob.upload_from_filename(file_path)
            
            # Make file public for easy access
            blob.make_public()
            
            url = blob.public_url
            logger.info(f"Audio recording uploaded: {url}")
            return url
            
        except Exception as e:
            logger.error(f"Failed to upload audio recording: {e}")
            return None
    
    # Analytics and reporting
    def get_emergency_statistics(self, user_id: Optional[str] = None,
                               days: int = 30) -> Dict[str, Any]:
        """
        Get emergency detection statistics
        
        Args:
            user_id: Optional user filter
            days: Number of days to include
            
        Returns:
            dict: Statistics data
        """
        try:
            if not self.initialized:
                return {}
            
            from datetime import timedelta
            start_date = datetime.now(timezone.utc) - timedelta(days=days)
            
            query = self.db.collection('emergencies')
            
            if user_id:
                query = query.where(filter=FieldFilter('user_id', '==', user_id))
            
            query = query.where(filter=FieldFilter('created_at', '>=', start_date))
            
            incidents = []
            for doc in query.stream():
                incidents.append(doc.to_dict())
            
            # Calculate statistics
            total_incidents = len(incidents)
            by_severity = {}
            by_type = {}
            
            for incident in incidents:
                severity = incident.get('severity', 'unknown')
                incident_type = incident.get('type', 'unknown')
                
                by_severity[severity] = by_severity.get(severity, 0) + 1
                by_type[incident_type] = by_type.get(incident_type, 0) + 1
            
            statistics = {
                'period_days': days,
                'total_incidents': total_incidents,
                'by_severity': by_severity,
                'by_type': by_type,
                'avg_incidents_per_day': total_incidents / days,
                'generated_at': datetime.now(timezone.utc).isoformat()
            }
            
            logger.info(f"Statistics generated: {total_incidents} incidents in {days} days")
            return statistics
            
        except Exception as e:
            logger.error(f"Failed to get emergency statistics: {e}")
            return {}
    
    # Live location tracking methods
    def add_location_update(self, incident_id: str, location_data: Dict[str, Any]) -> bool:
        """
        Add a location update to an incident's location history
        
        Args:
            incident_id: Incident identifier
            location_data: Location data with lat, lng, accuracy, timestamp
            
        Returns:
            bool: True if successful
        """
        try:
            if not self.initialized:
                return False
            
            incident_ref = self.db.collection('emergencies').document(incident_id)
            incident = incident_ref.get()
            
            if not incident.exists:
                logger.error(f"Incident {incident_id} not found")
                return False
            
            # Get current location history
            incident_data = incident.to_dict()
            location_history = incident_data.get('location_history', [])
            
            # Add new location point
            location_point = {
                'lat': location_data.get('lat'),
                'lng': location_data.get('lng'),
                'accuracy': location_data.get('accuracy', 0),
                'timestamp': location_data.get('timestamp') or datetime.now(timezone.utc).isoformat()
            }
            location_history.append(location_point)
            
            # Update incident with new location
            incident_ref.update({
                'location_history': location_history,
                'current_location': location_point,
                'location_tracking.last_update': datetime.now(timezone.utc),
                'updated_at': datetime.now(timezone.utc)
            })
            
            logger.info(f"Location update added to incident {incident_id}")
            return True
            
        except Exception as e:
            logger.error(f"Failed to add location update: {e}")
            return False
    
    def get_location_history(self, incident_id: str) -> Dict[str, Any]:
        """
        Get location history for an incident
        
        Args:
            incident_id: Incident identifier
            
        Returns:
            dict: Location history data
        """
        try:
            if not self.initialized:
                return {}
            
            incident_ref = self.db.collection('emergencies').document(incident_id)
            incident = incident_ref.get()
            
            if not incident.exists:
                return {}
            
            incident_data = incident.to_dict()
            location_history = incident_data.get('location_history', [])
            initial_location = incident_data.get('initial_location') or incident_data.get('location', {})
            
            # Calculate total distance traveled
            total_distance_km = self._calculate_total_distance(location_history)
            
            return {
                'incident_id': incident_id,
                'initial_location': initial_location,
                'current_location': incident_data.get('current_location'),
                'location_updates': location_history,
                'total_points': len(location_history),
                'total_distance_km': total_distance_km,
                'tracking_started': incident_data.get('location_tracking', {}).get('started_at'),
                'last_update': incident_data.get('location_tracking', {}).get('last_update')
            }
            
        except Exception as e:
            logger.error(f"Failed to get location history: {e}")
            return {}
    
    def _calculate_total_distance(self, location_history: List[Dict]) -> float:
        """
        Calculate total distance traveled from location history using Haversine formula
        
        Args:
            location_history: List of location points
            
        Returns:
            float: Total distance in kilometers
        """
        if len(location_history) < 2:
            return 0.0
        
        from math import radians, sin, cos, sqrt, atan2
        
        total_distance = 0.0
        
        for i in range(len(location_history) - 1):
            lat1 = location_history[i].get('lat')
            lng1 = location_history[i].get('lng')
            lat2 = location_history[i + 1].get('lat')
            lng2 = location_history[i + 1].get('lng')
            
            if not all([lat1, lng1, lat2, lng2]):
                continue
            
            # Haversine formula
            R = 6371  # Earth's radius in kilometers
            
            lat1_rad = radians(float(lat1))
            lat2_rad = radians(float(lat2))
            delta_lat = radians(float(lat2) - float(lat1))
            delta_lng = radians(float(lng2) - float(lng1))
            
            a = sin(delta_lat / 2) ** 2 + cos(lat1_rad) * cos(lat2_rad) * sin(delta_lng / 2) ** 2
            c = 2 * atan2(sqrt(a), sqrt(1 - a))
            
            distance = R * c
            total_distance += distance
        
        return round(total_distance, 3)
    
    def enable_location_tracking(self, incident_id: str) -> bool:
        """
        Enable live location tracking for an incident
        
        Args:
            incident_id: Incident identifier
            
        Returns:
            bool: True if successful
        """
        try:
            if not self.initialized:
                return False
            
            incident_ref = self.db.collection('emergencies').document(incident_id)
            incident_ref.update({
                'location_tracking': {
                    'enabled': True,
                    'started_at': datetime.now(timezone.utc),
                    'last_update': datetime.now(timezone.utc),
                    'update_interval_seconds': 10
                },
                'location_history': [],  # Initialize empty history
                'updated_at': datetime.now(timezone.utc)
            })
            
            logger.info(f"Location tracking enabled for incident {incident_id}")
            return True
            
        except Exception as e:
            logger.error(f"Failed to enable location tracking: {e}")
            return False
    
    def disable_location_tracking(self, incident_id: str) -> bool:
        """
        Disable live location tracking for an incident
        
        Args:
            incident_id: Incident identifier
            
        Returns:
            bool: True if successful
        """
        try:
            if not self.initialized:
                return False
            
            incident_ref = self.db.collection('emergencies').document(incident_id)
            incident_ref.update({
                'location_tracking.enabled': False,
                'location_tracking.stopped_at': datetime.now(timezone.utc),
                'updated_at': datetime.now(timezone.utc)
            })
            
            logger.info(f"Location tracking disabled for incident {incident_id}")
            return True
            
        except Exception as e:
            logger.error(f"Failed to disable location tracking: {e}")
            return False

# Global Firebase service instance
firebase_service = FirebaseService()

def initialize_firebase():
    """Initialize global Firebase service"""
    return firebase_service.initialize()


