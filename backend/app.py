"""
Flask Backend API for Critical Situation Detection App
Handles audio processing, emergency notifications, and user management
"""

from flask import Flask, request, jsonify, g
from flask_cors import CORS
from flask_socketio import SocketIO, emit
import os
import logging
import json
from typing import Dict, List, Optional, Any
import time
import uuid
import threading
from datetime import datetime, timezone, timedelta
import requests
import sys

from firebase_service import firebase_service
from dotenv import load_dotenv

# Import ML service
from ml_service import get_ml_detector

app = Flask(__name__)
app.config['SECRET_KEY'] = os.getenv('SECRET_KEY', 'critical-detection-key')
CORS(app)
socketio = SocketIO(app, cors_allowed_origins="*")

# Ensure environment variables are loaded from backend/.env regardless of CWD
try:
    load_dotenv(os.path.join(os.path.dirname(__file__), '.env'))
except Exception:
    pass
# Initialize logging
logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

# Global instances
ml_detector = None
firebase_ready = firebase_service.initialize()
if not firebase_ready:
    logger.warning("Firebase service not initialized. History features will be limited until credentials are provided.")

pending_emergencies: Dict[str, Dict] = {}
pending_lock = threading.Lock()
VERIFICATION_TIMEOUT_SECONDS = int(os.getenv('EMERGENCY_VERIFICATION_TIMEOUT', 120))
# VERIFICATION_TIMEOUT_SECONDS = 15


# ========================
# Sliding Window Prediction Tracker
# ========================
# Stores recent predictions per user for majority voting.
# Only triggers emergency if N out of M recent predictions are critical.
SLIDING_WINDOW_SIZE = 5       # keep last 5 predictions
SLIDING_WINDOW_THRESHOLD = 3  # need 3+ critical out of 5 to trigger
SLIDING_WINDOW_TTL = 60       # predictions older than 60 seconds are discarded

# Structure: { user_id: [ {probability, critical, timestamp}, ... ] }
_prediction_windows: Dict[str, list] = {}
_prediction_lock = threading.Lock()


def _add_prediction(user_id: str, probability: float, critical: bool, adjusted_score: float = 0.0):
    """Add a prediction to the user's sliding window."""
    import time
    now = time.time()
    entry = {
        'probability': probability,
        'adjusted_score': adjusted_score,
        'critical': critical,
        'timestamp': now,
    }
    with _prediction_lock:
        window = _prediction_windows.setdefault(user_id, [])
        # Remove stale entries
        window[:] = [e for e in window if (now - e['timestamp']) < SLIDING_WINDOW_TTL]
        window.append(entry)
        # Keep only last N
        if len(window) > SLIDING_WINDOW_SIZE:
            window[:] = window[-SLIDING_WINDOW_SIZE:]


def _check_sliding_window(user_id: str) -> Dict:
    """
    Check if the sliding window indicates a real emergency.
    Returns dict with: should_trigger, critical_count, window_size, predictions
    """
    import time
    now = time.time()
    with _prediction_lock:
        window = _prediction_windows.get(user_id, [])
        # Remove stale entries
        window[:] = [e for e in window if (now - e['timestamp']) < SLIDING_WINDOW_TTL]

    critical_count = sum(1 for e in window if e['critical'])
    avg_probability = sum(e['probability'] for e in window) / len(window) if window else 0.0
    avg_adjusted = sum(e['adjusted_score'] for e in window) / len(window) if window else 0.0

    should_trigger = critical_count >= SLIDING_WINDOW_THRESHOLD

    return {
        'should_trigger': should_trigger,
        'critical_count': critical_count,
        'window_size': len(window),
        'required': SLIDING_WINDOW_THRESHOLD,
        'avg_probability': round(avg_probability, 4),
        'avg_adjusted_score': round(avg_adjusted, 4),
    }


def _clear_prediction_window(user_id: str):
    """Clear the sliding window after an emergency is triggered."""
    with _prediction_lock:
        _prediction_windows.pop(user_id, None)

class EmergencyManager:
    """
    Handles emergency response coordination
    """
    
    def __init__(self):
        self.twilio_sid = os.getenv('TWILIO_SID')
        self.twilio_token = os.getenv('TWILIO_TOKEN')
        self.twilio_from = os.getenv('TWILIO_FROM_PHONE')
        self.twilio_messaging_service_sid = os.getenv('TWILIO_MESSAGING_SERVICE_SID')
        self.google_api_key = os.getenv('GOOGLE_MAPS_API_KEY')
        self.firebase_config = os.getenv('FIREBASE_CONFIG')
        
    def send_emergency_alert(self, user_id: str, location_data: Dict, audio_file: str = None):
        """
        Send emergency alert to authorities and contacts
        
        Args:
            user_id: User identifier
            location_data: User location information
            audio_file: Path to recorded audio file
        """
        alert_data = {
            'user_id': user_id,
            'timestamp': datetime.now(timezone.utc).isoformat(),
            'location': location_data,
            'audio_evidence': audio_file,
            'severity': location_data.get('severity', 'high'),
            'emergency_type': 'distress_detected'
        }
        
        # Placeholder for actual implementation
        logger.info(f"Emergency alert sent: {alert_data}")
        
        # Emit real-time notification to connected clients
        socketio.emit('emergency_detected', alert_data)
        
        return alert_data
    
    def send_sms_notification(self, phone_number: str, message: str, location: str = None):
        """
        Send SMS notification using Twilio Messaging Service

        Args:
            phone_number: Recipient phone number (E.164 format, e.g. +940716107950)
            message: Message to send
            location: User location for inclusion
        """
        try:
            if not all([self.twilio_sid, self.twilio_token]) or not (self.twilio_from or self.twilio_messaging_service_sid):
                logger.warning("Twilio credentials not configured - SMS simulation mode")
                logger.info(f"[SIMULATED SMS] To: {phone_number}, Message: {message}, Location: {location}")
                return True

            from twilio.rest import Client

            client = Client(self.twilio_sid, self.twilio_token)

            # Add location to message if provided
            full_message = message
            if location:
                full_message += f"\nLocation: {location}"

            # Use Messaging Service SID if available, otherwise fall back to From number
            create_kwargs = {
                'body': full_message,
                'to': phone_number,
            }
            if self.twilio_messaging_service_sid:
                create_kwargs['messaging_service_sid'] = self.twilio_messaging_service_sid
            else:
                create_kwargs['from_'] = self.twilio_from

            message_obj = client.messages.create(**create_kwargs)

            logger.info(f"SMS sent successfully to {phone_number}. SID: {message_obj.sid}")
            return True

        except Exception as e:
            logger.error(f"Failed to send SMS to {phone_number}: {e}")
            return False
    
    def call_emergency_services(self, phone_number: str):
        """
        Automatically call emergency services
        
        Args:
            phone_number: Emergency service number
        """
        try:
            logger.info(f"Emergency service call initiated: {phone_number}")
            return True
        except Exception as e:
            logger.error(f"Failed to call emergency services: {e}")
            return False

    def send_email_notification(self, email: str, subject: str, message: str) -> bool:
        """
        Send emergency notification via email
        """
        if not email:
            logger.warning("Email notification skipped - no email provided")
            return False

        smtp_server = os.getenv('SMTP_SERVER')
        smtp_port = int(os.getenv('SMTP_PORT', 587))
        smtp_username = os.getenv('SMTP_USERNAME')
        smtp_password = os.getenv('SMTP_PASSWORD')
        use_tls = os.getenv('SMTP_USE_TLS', 'true').lower() == 'true'
        from_email = os.getenv('SMTP_FROM_EMAIL', smtp_username or 'alerts@critical-detection.local')

        if not smtp_server or not smtp_username or not smtp_password:
            logger.info(f"[SIMULATED EMAIL] To: {email}, Subject: {subject}, Message: {message}")
            return True

        try:
            import smtplib
            from email.message import EmailMessage

            msg = EmailMessage()
            msg['Subject'] = subject
            msg['From'] = from_email
            msg['To'] = email
            msg.set_content(message)
            msg.add_alternative(message, subtype='html')
            with smtplib.SMTP(smtp_server, smtp_port, timeout=10) as server:
                if use_tls:
                    server.starttls()
                server.login(smtp_username, smtp_password)
                server.send_message(msg)

            logger.info(f"Emergency email sent successfully to {email}")
            return True
        except Exception as e:
            logger.error(f"Failed to send emergency email: {e}")
            return False

class LocationService:
    """
    Handles location services and geocoding
    """
    
    def __init__(self):
        self.google_api_key = os.getenv('GOOGLE_MAPS_API_KEY')
    
    def get_current_location(self) -> Dict:
        """
        Get current user location (simplified for demo)
        
        Returns:
            Location dictionary with coordinates
        """
        # In production, this would integrate with GPS services
        return {
            'lat': 'request.json.lat' if request.json and 'lat' in request.json else '0.0',
            'lng': 'request.json.lng' if request.json and 'lng' in request.json else '0.0',
            'address': 'Current Location',
            'accuracy': 'high'
        }
    
    def get_reverse_geocode(self, lat: float, lng: float) -> Dict:
        """
        Get address from coordinates
        
        Args:
            lat: Latitude
            lng: Longitude
            
        Returns:
            Location information
        """
        return {
            'lat': lat,
            'lng': lng,
            'address': f'Location: {lat:.6f}, {lng:.6f}',
            'accuracy': 'medium'
        }

# Initialize services
emergency_manager = EmergencyManager()
location_service = LocationService()

def _get_auth_user_id(explicit_user_id: Optional[str] = None) -> Optional[str]:
    """
    Resolve user_id from Authorization: Bearer <idToken> if present; otherwise use explicit_user_id.
    """
    auth_header = request.headers.get('Authorization') or request.headers.get('authorization')
    if auth_header and auth_header.lower().startswith('bearer '):
        id_token = auth_header.split(' ', 2)[1].strip()
        info = firebase_service.verify_id_token(id_token)
        if info and info.get('uid'):
            return info['uid']
    return explicit_user_id
@app.before_request
def _log_request_start():
    try:
        g.request_start_time = time.time()
        g.request_id = str(uuid.uuid4())
        logger.info(
            "[req:%s] %s %s args=%s json_keys=%s origin=%s",
            g.request_id,
            request.method,
            request.path,
            dict(request.args) if request.args else {},
            list((request.json or {}).keys()) if request.is_json else [],
            request.headers.get('Origin'),
        )
    except Exception:
        # Avoid breaking requests due to logging
        pass

@app.after_request
def _log_request_end(response):
    try:
        duration_ms = None
        if hasattr(g, 'request_start_time'):
            duration_ms = int((time.time() - g.request_start_time) * 1000)
        req_id = getattr(g, 'request_id', '-')
        logger.info(
            "[req:%s] %s %s -> %s (%sms)",
            req_id,
            request.method,
            request.path,
            response.status_code,
            duration_ms if duration_ms is not None else "n/a",
        )
    except Exception:
        pass
    return response

def _compose_emergency_email_message(
    user_id: str,
    subject: str,
    location: Dict,
    analysis: Optional[Dict] = None,
    incident_id: Optional[str] = None,
    note_lines: Optional[List[str]] = None,
    message_template: Optional[str] = None,
) -> str:
    """
    Compose a simple, clean emergency alert email with priority on location.
    """
    # Extract location data
    lat = location.get('lat') if isinstance(location, dict) else None
    lng = location.get('lng') if isinstance(location, dict) else None
    address = location.get('address') if isinstance(location, dict) else None
    
    # Format coordinates and map link
    if lat is not None and lng is not None:
        try:
            lat_str = f"{float(lat):.6f}"
            lng_str = f"{float(lng):.6f}"
            map_link = f"https://maps.google.com/?q={lat_str},{lng_str}"
            coords_display = f"{lat_str}, {lng_str}"
        except Exception:
            lat_str = str(lat)
            lng_str = str(lng)
            map_link = f"https://maps.google.com/?q={lat_str},{lng_str}"
            coords_display = f"{lat_str}, {lng_str}"
    else:
        map_link = "#"
        coords_display = "Location unavailable"
    
    # Format timestamp
    timestamp = datetime.now(timezone.utc).strftime("%B %d, %Y at %I:%M %p UTC")
    
    # Extract analysis info
    classification = "Manual Emergency"
    severity = "CRITICAL"
    
    if analysis:
        classification = analysis.get('classification', 'Manual Emergency')
        if classification == 'manual' or classification == 'manual_trigger':
            classification = "Manual Emergency"
        elif classification == 'voice_trigger':
            classification = "Voice Trigger Emergency"
        severity = analysis.get('severity', 'CRITICAL')
    
    # Compose simple HTML email with location priority
    html_email = f"""<!DOCTYPE html>
<html>
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
</head>
<body style="margin:0;padding:0;font-family:Arial,sans-serif;background-color:#f4f4f4;">
    <table width="100%" cellpadding="0" cellspacing="0" border="0" style="background-color:#f4f4f4;padding:20px 0;">
        <tr>
            <td align="center">
                <table width="600" cellpadding="0" cellspacing="0" border="0" style="background-color:#ffffff;border-radius:8px;overflow:hidden;box-shadow:0 2px 8px rgba(0,0,0,0.1);">
                    
                    <!-- Header -->
                    <tr>
                        <td style="background-color:#dc3545;padding:30px;text-align:center;">
                            <h1 style="color:#ffffff;margin:0;font-size:24px;font-weight:bold;">
                                🚨 EMERGENCY ALERT
                            </h1>
                            <p style="color:#ffffff;margin:8px 0 0 0;font-size:14px;">Critical Situation Detected</p>
                        </td>
                    </tr>
                    
                    <!-- Severity Badge -->
                    <tr>
                        <td style="background-color:#fff3cd;padding:15px;text-align:center;border-bottom:3px solid #ffc107;">
                            <p style="margin:0;color:#856404;font-size:18px;font-weight:bold;">
                                ⚠️ SEVERITY: {severity}
                            </p>
                        </td>
                    </tr>
                    
                    <!-- LOCATION PRIORITY SECTION -->
                    <tr>
                        <td style="padding:0;">
                            <table width="100%" cellpadding="0" cellspacing="0" border="0">
                                <tr>
                                    <td style="background:linear-gradient(135deg,#667eea 0%,#764ba2 100%);background-color:#667eea;padding:30px;text-align:center;">
                                        <h2 style="color:#ffffff;margin:0 0 15px 0;font-size:22px;font-weight:bold;">
                                            📍 EMERGENCY LOCATION
                                        </h2>
                                        <div style="background-color:rgba(255,255,255,0.2);border-radius:8px;padding:20px;margin:15px 0;">
                                            <p style="color:#ffffff;margin:0 0 8px 0;font-size:16px;font-weight:bold;">GPS Coordinates:</p>
                                            <p style="color:#ffffff;margin:0;font-size:18px;font-family:monospace;font-weight:bold;">
                                                {coords_display}
                                            </p>
                                            {f'<p style="color:#ffffff;margin:12px 0 0 0;font-size:14px;">{address}</p>' if address else ''}
                                        </div>
                                        <a href="{map_link}" style="display:inline-block;background-color:#ffffff;color:#667eea;padding:15px 40px;text-decoration:none;border-radius:6px;font-weight:bold;font-size:16px;margin-top:15px;">
                                            🗺️ OPEN IN GOOGLE MAPS
                                        </a>
                                    </td>
                                </tr>
                            </table>
                        </td>
                    </tr>
                    
                    <!-- Alert Details -->
                    <tr>
                        <td style="padding:30px;">
                            <h3 style="color:#333333;margin:0 0 15px 0;font-size:18px;">Alert Details</h3>
                            
                            <table width="100%" cellpadding="0" cellspacing="0" border="0" style="margin-bottom:20px;">
                                <tr>
                                    <td style="padding:12px;background-color:#f8f9fa;border-radius:4px;">
                                        <p style="margin:0;color:#666666;font-size:12px;">TYPE</p>
                                        <p style="margin:5px 0 0 0;color:#333333;font-size:16px;font-weight:bold;">{classification}</p>
                                    </td>
                                    <td style="width:20px;"></td>
                                    <td style="padding:12px;background-color:#f8f9fa;border-radius:4px;">
                                        <p style="margin:0;color:#666666;font-size:12px;">TIME</p>
                                        <p style="margin:5px 0 0 0;color:#333333;font-size:16px;font-weight:bold;">{timestamp}</p>
                                    </td>
                                </tr>
                            </table>
                            
                            {f'<div style="background-color:#fff3cd;border-left:4px solid #ffc107;padding:15px;margin:20px 0;border-radius:4px;"><p style="margin:0;color:#856404;font-size:14px;line-height:1.6;"><strong>Message:</strong> {message_template}</p></div>' if message_template else ''}
                            
                            {f'<div style="margin:15px 0;"><p style="margin:0 0 8px 0;color:#666666;font-size:12px;">Additional Information:</p><ul style="margin:0;padding-left:20px;color:#333333;">{"".join([f"<li>{note}</li>" for note in note_lines])}</ul></div>' if note_lines else ''}
                            
                            <!-- Action Required -->
                            <div style="background-color:#fff3cd;border:2px solid #ffc107;padding:20px;margin:25px 0;border-radius:6px;text-align:center;">
                                <p style="margin:0 0 10px 0;color:#856404;font-size:16px;font-weight:bold;">
                                    ⚡ IMMEDIATE ACTION REQUIRED
                                </p>
                                <p style="margin:0;color:#666666;font-size:14px;line-height:1.6;">
                                    Please attempt to contact this person immediately.<br>
                                    If you cannot reach them, contact local authorities at the location shown above.
                                </p>
                            </div>
                            
                            {f'<p style="margin:20px 0 0 0;color:#999999;font-size:11px;">Incident ID: {incident_id}</p>' if incident_id else ''}
                        </td>
                    </tr>
                    
                    <!-- Footer -->
                    <tr>
                        <td style="background-color:#f8f9fa;padding:20px;text-align:center;border-top:1px solid #dee2e6;">
                            <p style="margin:0;color:#6c757d;font-size:12px;">
                                This is an automated emergency alert from Critical Situation Detection System
                            </p>
                            <p style="margin:8px 0 0 0;color:#adb5bd;font-size:11px;">
                                Please do not reply to this email
                            </p>
                        </td>
                    </tr>
                    
                </table>
            </td>
        </tr>
    </table>
</body>
</html>"""
    
    return html_email

def _send_sms_alerts_to_contacts(
    contacts: List[Dict],
    location: Dict,
    alert_type: str = "AI Detection",
) -> int:
    """
    Send SMS alerts to all contacts that have a phone number.

    Args:
        contacts: List of contact dicts with optional 'phone' key
        location: Location dict with 'lat' and 'lng'
        alert_type: Type of alert (e.g. 'AI Detection', 'Manual Trigger', 'Escalation')

    Returns:
        Number of SMS successfully sent
    """
    sent = 0
    if not contacts:
        return sent

    lat = location.get('lat', 0)
    lng = location.get('lng', 0)
    maps_link = f"https://maps.google.com/?q={lat},{lng}"

    for contact in contacts:
        phone = contact.get('phone')
        if not phone:
            continue
        name = contact.get('name', 'Contact')
        sms_body = (
            f"🚨 EMERGENCY ALERT ({alert_type})\n"
            f"A critical situation has been detected. "
            f"Please check on the user immediately.\n"
            f"📍 Location: {maps_link}"
        )
        if emergency_manager.send_sms_notification(phone, sms_body):
            sent += 1
            logger.info(f"SMS alert sent to {name} ({phone})")
        else:
            logger.warning(f"SMS alert failed for {name} ({phone})")

    return sent


def _send_email_alerts_to_contacts(
    user_id: str,
    contacts: List[Dict],
    subject: str,
    location: Dict,
    analysis: Optional[Dict] = None,
    incident_id: Optional[str] = None,
    message_template: Optional[str] = None,
    note_lines: Optional[List[str]] = None,
) -> int:
    sent = 0
    if not contacts:
        return sent
    message = _compose_emergency_email_message(
        user_id=user_id,
        subject=subject,
        location=location,
        analysis=analysis,
        incident_id=incident_id,
        message_template=message_template,
        note_lines=note_lines,
    )
    for contact in contacts:
        email = contact.get('email')
        if not email:
            continue
        if emergency_manager.send_email_notification(email, subject, message):
            sent += 1
    return sent

def _notify_contacts_via_email(user_id: str, incident_id: str, contacts: List[Dict], location: Dict, analysis: Dict):
    """
    Send escalated email alerts to contacts after verification timeout.
    This is the SECOND email sent only if user fails to enter safety code.
    """
    if not contacts:
        logger.warning(f"No email contacts configured for user {user_id}; skipping escalation for incident {incident_id}")
        firebase_service.update_incident_status(
            incident_id,
            'escalated',
            {'notification_result': 'no_email_contacts'}
        )
        return

    subject = "🚨 URGENT: Emergency Alert - No Response from User"
    
    # Use the HTML email template with escalation note
    message = _compose_emergency_email_message(
        user_id=user_id,
        subject=subject,
        location=location,
        analysis=analysis,
        incident_id=incident_id,
        message_template="⚠️ VERIFICATION TIMEOUT: The user did not respond with their safety code within the required time window.",
        note_lines=[
            "This is an ESCALATED alert - initial detection occurred but user failed to verify their safety.",
            "No safety code was provided within the verification window.",
            "Please attempt to reach the user immediately to confirm their safety.",
        ],
    )

    for contact in contacts:
        email = contact.get('email')
        if not email:
            continue
        emergency_manager.send_email_notification(email, subject, message)

    firebase_service.update_incident_status(
        incident_id,
        'escalated',
        {
            'response_sent': True,
            'notification_result': 'email_dispatched',
            'escalated_at': datetime.now(timezone.utc),
        }
    )

    socketio.emit('emergency_escalated', {
        'incident_id': incident_id,
        'user_id': user_id,
        'timestamp': datetime.now(timezone.utc).isoformat(),
        'notification_type': 'email',
    })


def _send_live_tracking_email(user_id: str, contacts: List[Dict], incident_id: str, initial_location: Dict):
    """
    Send live tracking email with real-time location link
    This is sent 30 seconds after initial detection
    """
    if not contacts:
        logger.warning(f"No contacts for live tracking email; incident {incident_id}")
        return
    
    subject = "🔴 LIVE TRACKING ACTIVE - Real-time Location Updates"
    
    # Get current location from Firebase
    location_history = firebase_service.get_location_history(incident_id)
    current_location = location_history.get('current_location') or initial_location
    
    lat = current_location.get('lat')
    lng = current_location.get('lng')
    
    # Create tracking link (for now, just Google Maps - in future, this would be a custom tracking page)
    tracking_link = f"https://maps.google.com/?q={lat},{lng}"
    
    # Compose live tracking email
    html_email = f"""<!DOCTYPE html>
<html>
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
</head>
<body style="margin:0;padding:0;font-family:Arial,sans-serif;background-color:#f4f4f4;">
    <table width="100%" cellpadding="0" cellspacing="0" border="0" style="background-color:#f4f4f4;padding:20px 0;">
        <tr>
            <td align="center">
                <table width="600" cellpadding="0" cellspacing="0" border="0" style="background-color:#ffffff;border-radius:8px;overflow:hidden;box-shadow:0 2px 8px rgba(0,0,0,0.1);">
                    
                    <!-- Header -->
                    <tr>
                        <td style="background:linear-gradient(135deg,#ff4444 0%,#cc0000 100%);padding:30px;text-align:center;">
                            <h1 style="color:#ffffff;margin:0;font-size:24px;font-weight:bold;">
                                🔴 LIVE TRACKING ACTIVE
                            </h1>
                            <p style="color:#ffffff;margin:8px 0 0 0;font-size:14px;">Real-time Location Updates</p>
                        </td>
                    </tr>
                    
                    <!-- Live Tracking Info -->
                    <tr>
                        <td style="padding:30px;">
                            <div style="background-color:#fff3cd;border-left:4px solid #ffc107;padding:20px;margin-bottom:25px;border-radius:4px;">
                                <p style="margin:0;color:#856404;font-size:16px;font-weight:bold;">📍 Live location tracking is now active</p>
                                <p style="margin:10px 0 0 0;color:#856404;font-size:14px;">The system is continuously monitoring the user's location and sending updates every few seconds.</p>
                            </div>
                            
                            <h3 style="color:#333333;margin:0 0 15px 0;font-size:18px;">Current Location</h3>
                            
                            <div style="background-color:#f8f9fa;border-radius:8px;padding:20px;margin-bottom:25px;">
                                <p style="margin:0 0 8px 0;color:#666666;font-size:12px;">GPS COORDINATES</p>
                                <p style="margin:0;color:#333333;font-size:18px;font-family:monospace;font-weight:bold;">
                                    {lat:.6f}, {lng:.6f}
                                </p>
                            </div>
                            
                            <!-- Tracking Link Button -->
                            <div style="text-align:center;margin:30px 0;">
                                <a href="{tracking_link}" style="display:inline-block;background-color:#ff4444;color:#ffffff;padding:15px 40px;text-decoration:none;border-radius:6px;font-weight:bold;font-size:16px;">
                                    🗺️ VIEW LIVE LOCATION
                                </a>
                            </div>
                            
                            <div style="background-color:#e7f3ff;border-left:4px solid:#2196F3;padding:15px;margin:20px 0;border-radius:4px;">
                                <p style="margin:0;color:#0c5460;font-size:14px;line-height:1.6;">
                                    <strong>ℹ️ How it works:</strong><br>
                                    • Location updates are sent automatically every 5 meters<br>
                                    • Click the button above to see the current location on Google Maps<br>
                                    • Tracking will stop when the user verifies their safety or after 30 minutes
                                </p>
                            </div>
                            
                            <p style="margin:20px 0 0 0;color:#999999;font-size:11px;">Incident ID: {incident_id}</p>
                        </td>
                    </tr>
                    
                    <!-- Footer -->
                    <tr>
                        <td style="background-color:#f8f9fa;padding:20px;text-align:center;border-top:1px solid #dee2e6;">
                            <p style="margin:0;color:#6c757d;font-size:12px;">
                                This is an automated live tracking notification from Critical Situation Detection System
                            </p>
                        </td>
                    </tr>
                    
                </table>
            </td>
        </tr>
    </table>
</body>
</html>"""
    
    # Send to all contacts
    for contact in contacts:
        email = contact.get('email')
        if not email:
            continue
        emergency_manager.send_email_notification(email, subject, html_email)
    
    logger.info(f"Live tracking email sent for incident {incident_id}")


def _send_final_summary_email(user_id: str, contacts: List[Dict], incident_id: str):
    """
    Send final summary email when emergency is resolved
    Shows initial location, final location, and distance traveled
    """
    if not contacts:
        logger.warning(f"No contacts for final summary email; incident {incident_id}")
        return
    
    # Get location history from Firebase
    location_history = firebase_service.get_location_history(incident_id)
    
    initial_location = location_history.get('initial_location', {})
    current_location = location_history.get('current_location', {})
    total_distance_km = location_history.get('total_distance_km', 0)
    total_points = location_history.get('total_points', 0)
    
    initial_lat = initial_location.get('lat', 0)
    initial_lng = initial_location.get('lng', 0)
    final_lat = current_location.get('lat', 0) if current_location else initial_lat
    final_lng = current_location.get('lng', 0) if current_location else initial_lng
    
    subject = "✅ Emergency Resolved - Location Summary"
    
    # Compose final summary email
    html_email = f"""<!DOCTYPE html>
<html>
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
</head>
<body style="margin:0;padding:0;font-family:Arial,sans-serif;background-color:#f4f4f4;">
    <table width="100%" cellpadding="0" cellspacing="0" border="0" style="background-color:#f4f4f4;padding:20px 0;">
        <tr>
            <td align="center">
                <table width="600" cellpadding="0" cellspacing="0" border="0" style="background-color:#ffffff;border-radius:8px;overflow:hidden;box-shadow:0 2px 8px rgba(0,0,0,0.1);">
                    
                    <!-- Header -->
                    <tr>
                        <td style="background:linear-gradient(135deg,#28a745 0%,#218838 100%);padding:30px;text-align:center;">
                            <h1 style="color:#ffffff;margin:0;font-size:24px;font-weight:bold;">
                                ✅ EMERGENCY RESOLVED
                            </h1>
                            <p style="color:#ffffff;margin:8px 0 0 0;font-size:14px;">Location Summary</p>
                        </td>
                    </tr>
                    
                    <!-- Resolution Info -->
                    <tr>
                        <td style="padding:30px;">
                            <div style="background-color:#d4edda;border-left:4px solid #28a745;padding:20px;margin-bottom:25px;border-radius:4px;">
                                <p style="margin:0;color:#155724;font-size:16px;font-weight:bold;">✓ User has verified their safety</p>
                                <p style="margin:10px 0 0 0;color:#155724;font-size:14px;">The emergency has been resolved and location tracking has stopped.</p>
                            </div>
                            
                            <h3 style="color:#333333;margin:0 0 15px 0;font-size:18px;">Location Summary</h3>
                            
                            <!-- Initial Location -->
                            <div style="background-color:#f8f9fa;border-radius:8px;padding:20px;margin-bottom:15px;">
                                <p style="margin:0 0 8px 0;color:#666666;font-size:12px;">INITIAL DETECTION LOCATION</p>
                                <p style="margin:0;color:#333333;font-size:16px;font-family:monospace;font-weight:bold;">
                                    {initial_lat:.6f}, {initial_lng:.6f}
                                </p>
                                <a href="https://maps.google.com/?q={initial_lat},{initial_lng}" style="display:inline-block;margin-top:10px;color:#007bff;text-decoration:none;font-size:14px;">
                                    📍 View on map
                                </a>
                            </div>
                            
                            <!-- Final Location -->
                            <div style="background-color:#f8f9fa;border-radius:8px;padding:20px;margin-bottom:15px;">
                                <p style="margin:0 0 8px 0;color:#666666;font-size:12px;">FINAL LOCATION</p>
                                <p style="margin:0;color:#333333;font-size:16px;font-family:monospace;font-weight:bold;">
                                    {final_lat:.6f}, {final_lng:.6f}
                                </p>
                                <a href="https://maps.google.com/?q={final_lat},{final_lng}" style="display:inline-block;margin-top:10px;color:#007bff;text-decoration:none;font-size:14px;">
                                    📍 View on map
                                </a>
                            </div>
                            
                            <!-- Statistics -->
                            <div style="background-color:#e7f3ff;border-radius:8px;padding:20px;margin-bottom:25px;">
                                <table width="100%" cellpadding="0" cellspacing="0" border="0">
                                    <tr>
                                        <td style="padding:10px;">
                                            <p style="margin:0;color:#666666;font-size:12px;">DISTANCE TRAVELED</p>
                                            <p style="margin:5px 0 0 0;color:#333333;font-size:20px;font-weight:bold;">{total_distance_km:.2f} km</p>
                                        </td>
                                        <td style="padding:10px;">
                                            <p style="margin:0;color:#666666;font-size:12px;">LOCATION UPDATES</p>
                                            <p style="margin:5px 0 0 0;color:#333333;font-size:20px;font-weight:bold;">{total_points}</p>
                                        </td>
                                    </tr>
                                </table>
                            </div>
                            
                            <div style="background-color:#d1ecf1;border-left:4px solid:#17a2b8;padding:15px;margin:20px 0;border-radius:4px;">
                                <p style="margin:0;color:#0c5460;font-size:14px;line-height:1.6;">
                                    <strong>ℹ️ Summary:</strong><br>
                                    The user was tracked from the initial detection point to their final location. All location data has been securely stored and will be retained for 30 days.
                                </p>
                            </div>
                            
                            <p style="margin:20px 0 0 0;color:#999999;font-size:11px;">Incident ID: {incident_id}</p>
                        </td>
                    </tr>
                    
                    <!-- Footer -->
                    <tr>
                        <td style="background-color:#f8f9fa;padding:20px;text-align:center;border-top:1px solid #dee2e6;">
                            <p style="margin:0;color:#6c757d;font-size:12px;">
                                This is an automated resolution notification from Critical Situation Detection System
                            </p>
                        </td>
                    </tr>
                    
                </table>
            </td>
        </tr>
    </table>
</body>
</html>"""
    
    # Send to all contacts
    for contact in contacts:
        email = contact.get('email')
        if not email:
            continue
        emergency_manager.send_email_notification(email, subject, html_email)
    
    logger.info(f"Final summary email sent for incident {incident_id}")



def schedule_emergency_verification(user_id: str, incident_id: str, location: Dict, analysis: Dict) -> Dict[str, Any]:
    # Get contacts with original emails for sending
    contacts = firebase_service.get_emergency_contacts(user_id, include_original_email=True)
    email_contacts = [contact for contact in contacts if contact.get('email')]
    deadline = datetime.now(timezone.utc) + timedelta(seconds=VERIFICATION_TIMEOUT_SECONDS)

    firebase_service.update_incident_status(
        incident_id,
        'pending_verification',
        {
            'verification_deadline': deadline,
            'response_sent': False,
        }
    )

    sms_contacts = [contact for contact in contacts if contact.get('phone')]

    def escalation_task():
        with pending_lock:
            pending = pending_emergencies.pop(incident_id, None)
        if not pending:
            logger.info(f"Incident {incident_id} already resolved before escalation")
            return
        _notify_contacts_via_email(user_id, incident_id, email_contacts, location, analysis)
        # Also send escalation SMS
        if sms_contacts:
            sms_sent = _send_sms_alerts_to_contacts(sms_contacts, location, alert_type="ESCALATION - No Response")
            logger.info(f"Escalation SMS sent: {sms_sent}/{len(sms_contacts)} for incident {incident_id}")

    timer = threading.Timer(VERIFICATION_TIMEOUT_SECONDS, escalation_task)
    with pending_lock:
        pending_emergencies[incident_id] = {
            'timer': timer,
            'user_id': user_id,
            'contacts': email_contacts,
            'location': location,
            'analysis': analysis,
            'deadline': deadline,
        }
    timer.start()

    return {
        'deadline': deadline,
        'requires_verification': bool(email_contacts),
        'email_contacts': len(email_contacts),
    }

@app.route('/health', methods=['GET'])
def health_check():
    """Health check endpoint"""
    return jsonify({
        'status': 'healthy',
        'timestamp': datetime.now(timezone.utc).isoformat(),
        'version': '1.0.0'
    })

@app.route('/api/audio/process', methods=['POST'])
def process_audio():
    """
    Process uploaded audio for distress detection
    
    Expected JSON payload:
    {
        "audio_data": "base64_encoded_audio",
        "user_id": "user123",
        "location": {...}
    }
    """
    try:
        data = request.json
        user_id = _get_auth_user_id(data.get('user_id')) or str(uuid.uuid4())
        audio_data = data.get('audio_data', '')
        location = data.get('location', {})
        
        if not audio_data:
            return jsonify({'error': 'No audio data provided'}), 400
        
        # Initialize ML detector if not already done
        global ml_detector
        if ml_detector is None:
            ml_detector = get_ml_detector()
        
        # Get user's custom detection threshold (default: 0.7 = 70% to reduce false positives)
        detection_threshold = 0.7  # Default higher threshold to reduce false positives
        if firebase_service.initialized or firebase_service.initialize():
            try:
                user_settings = firebase_service.get_user_settings(user_id)
                custom_threshold = user_settings.get('detection_threshold')
                if custom_threshold is not None:
                    # Ensure threshold is between 0.5 and 0.95 (reasonable range)
                    detection_threshold = max(0.5, min(0.95, float(custom_threshold)))
                    logger.info(f"[req:{getattr(g, 'request_id', '-')}] Using custom threshold {detection_threshold} for user {user_id}")
                else:
                    logger.info(f"[req:{getattr(g, 'request_id', '-')}] Using default threshold {detection_threshold} for user {user_id}")
            except Exception as e:
                logger.warning(f"Failed to get user threshold, using default: {e}")
        
        # ========================
        # STAGE 1 + 2: ML Prediction + Multi-Feature + Two-Stage Verification
        # ========================
        analysis_result = ml_detector.analyze_audio_base64(audio_data, threshold=detection_threshold)

        if not analysis_result.get('success'):
            return jsonify({'error': analysis_result.get('error', 'Analysis failed')}), 500

        probability = analysis_result.get('distress_probability', 0.0)
        adjusted_score = analysis_result.get('adjusted_score', probability)
        classification = analysis_result.get('classification', 'unknown')
        stage2_critical = analysis_result.get('critical', False)
        verification = analysis_result.get('verification', {})
        audio_features = analysis_result.get('audio_features', {})

        logger.info(
            f"[req:{getattr(g, 'request_id', '-')}] "
            f"Stage1 ML: prob={probability:.3f} ({(probability*100):.1f}%) | "
            f"Stage2 Verify: adjusted={adjusted_score:.3f}, "
            f"checks={verification.get('checks_passed', '?')}/{verification.get('checks_total', '?')}, "
            f"passed={verification.get('passed', '?')} | "
            f"Features: energy={audio_features.get('mean_energy', 0):.4f}, "
            f"duration={audio_features.get('active_duration', 0)}s, "
            f"hi_freq={audio_features.get('high_freq_ratio', 0):.3f} | "
            f"class={classification}, threshold={detection_threshold:.2f}"
        )

        # ========================
        # STAGE 3: Sliding Window Majority Voting
        # ========================
        # Add this prediction to the user's sliding window
        _add_prediction(user_id, probability, stage2_critical, adjusted_score)
        window_result = _check_sliding_window(user_id)

        # Final decision: sliding window must also agree
        is_critical = stage2_critical and window_result['should_trigger']

        if stage2_critical and not window_result['should_trigger']:
            logger.info(
                f"[req:{getattr(g, 'request_id', '-')}] "
                f"Sliding window HELD: {window_result['critical_count']}/{window_result['window_size']} "
                f"critical (need {window_result['required']}). Waiting for more evidence."
            )
            classification = "potential_distress"

        if is_critical:
            logger.info(
                f"[req:{getattr(g, 'request_id', '-')}] "
                f"ALL 3 STAGES PASSED: ML + Verification + Window "
                f"({window_result['critical_count']}/{window_result['window_size']} critical). "
                f"TRIGGERING EMERGENCY."
            )
            # Clear the window after triggering to avoid re-triggering
            _clear_prediction_window(user_id)

        result = {
            'probability': probability,
            'adjusted_score': adjusted_score,
            'classification': classification,
            'severity': analysis_result['severity'],
            'confidence': analysis_result['confidence'],
            'timestamp': datetime.now(timezone.utc).isoformat(),
            'user_id': user_id,
            'critical': is_critical,
            'verification': verification,
            'sliding_window': window_result,
            'audio_features': audio_features,
        }

        # If all 3 stages confirm critical, initiate verification flow
        if result['critical']:
            incident_id = None
            verification_data = {}
            if firebase_service.initialized or firebase_service.initialize():
                incident_payload = {
                    'user_id': user_id,
                    'type': 'audio_detection',
                    'severity': analysis_result.get('severity', 'unknown'),
                    'location': location,
                    'initial_location': location,  # Store initial detection location
                    'audio_recording_url': None,
                    'audio_classification': analysis_result.get('classification'),
                    'audio_confidence': analysis_result.get('distress_probability', 0.0),
                    'status': 'pending_verification',
                }
                incident_id = firebase_service.create_emergency_incident(incident_payload)
                if incident_id:
                    # Enable live location tracking
                    firebase_service.enable_location_tracking(incident_id)
                    logger.info(f"[req:{getattr(g, 'request_id', '-')}] Live location tracking enabled for incident {incident_id}")
                    
                    verification_data = schedule_emergency_verification(
                        user_id=user_id,
                        incident_id=incident_id,
                        location=location,
                        analysis=analysis_result,
                    )
                    result['incident_id'] = incident_id
                    result['verification_required'] = verification_data.get('requires_verification', False)
                    deadline = verification_data.get('deadline')
                    if deadline:
                        result['verification_deadline'] = deadline.isoformat()

                    user_settings = firebase_service.get_user_settings(user_id)
                    result['has_emergency_pin'] = user_settings.get('has_emergency_pin', False)

                    # Immediately notify contacts via email AND SMS (even before verification timeout)
                    try:
                        # Get contacts with original emails for sending alerts
                        contacts_all = firebase_service.get_emergency_contacts(user_id, include_original_email=True)
                        email_contacts = [c for c in contacts_all if c.get('email')]
                        sms_contacts = [c for c in contacts_all if c.get('phone')]
                        logger.info(
                            "[req:%s] ML critical: notifying %d email + %d SMS contacts; incident_id=%s",
                            getattr(g, 'request_id', '-'),
                            len(email_contacts),
                            len(sms_contacts),
                            incident_id,
                        )
                        # Send SMS alerts
                        if sms_contacts:
                            sms_sent = _send_sms_alerts_to_contacts(sms_contacts, location, alert_type="AI Detection")
                            logger.info("[req:%s] SMS alerts sent: %d/%d", getattr(g, 'request_id', '-'), sms_sent, len(sms_contacts))
                        if email_contacts:
                            # Send initial alert with detection location
                            _send_email_alerts_to_contacts(
                                user_id=user_id,
                                contacts=email_contacts,
                                subject="🚨 Emergency Alert - Distress Detected by AI",
                                location=location,
                                analysis=analysis_result,
                                incident_id=incident_id,
                                message_template="Our AI system has detected signs of distress in audio analysis. The user has been notified to verify their safety.",
                                note_lines=[
                                    "This alert was automatically generated by AI audio analysis.",
                                    f"The user has {VERIFICATION_TIMEOUT_SECONDS} seconds to enter their safety code.",
                                    "🔴 LIVE LOCATION TRACKING IS NOW ACTIVE - You will receive another email with a live tracking link in 30 seconds.",
                                    "If no response is received, you will receive an escalated urgent alert.",
                                ],
                            )
                            
                            # Schedule live tracking email to be sent after 30 seconds
                            def send_live_tracking_email():
                                try:
                                    _send_live_tracking_email(
                                        user_id=user_id,
                                        contacts=email_contacts,
                                        incident_id=incident_id,
                                        initial_location=location,
                                    )
                                except Exception as e:
                                    logger.exception("Failed to send live tracking email")
                            
                            # Schedule email for 30 seconds later
                            tracking_email_timer = threading.Timer(30.0, send_live_tracking_email)
                            tracking_email_timer.start()
                    except Exception as e:
                        logger.exception("Failed to send immediate ML email alerts")

                    socketio.emit('emergency_detected', {
                        'incident_id': incident_id,
                        'user_id': user_id,
                        'severity': analysis_result.get('severity', 'unknown'),
                        'classification': analysis_result.get('classification'),
                        'probability': analysis_result.get('distress_probability'),
                        'verification_deadline': deadline.isoformat() if deadline else None,
                        'verification_required': verification_data.get('requires_verification', False),
                        'has_emergency_pin': result.get('has_emergency_pin', False),
                        'location': location,
                    })
        
        return jsonify(result)
        
    except Exception as e:
        logger.error(f"Audio processing error: {e}")
        return jsonify({'error': 'Audio processing failed'}), 500

@app.route('/api/audio/save', methods=['POST'])
def save_audio_recording():
    """
    Save audio recording with metadata
    """
    try:
        data = request.json
        user_id = _get_auth_user_id(data.get('user_id')) or str(uuid.uuid4())
        
        # Create recordings directory if not exists
        os.makedirs('recordings', exist_ok=True)
        
        # Generate unique recording ID
        recording_id = str(uuid.uuid4())
        filename = f"recordings/{recording_id}.json"
        
        # Save metadata
        metadata = {
            'recording_id': recording_id,
            'user_id': user_id,
            'timestamp': datetime.now(timezone.utc).isoformat(),
            'duration': data.get('duration', 0),
            'location': data.get('location', {}),
            'type': data.get('type', 'emergency'),
            'sensitivity': data.get('sensitivity', 0.5)
        }
        
        with open(filename, 'w') as f:
            json.dump(metadata, f, indent=2)
        
        return jsonify({
            'recording_id': recording_id,
            'status': 'saved',
            'filename': filename
        })
        
    except Exception as e:
        logger.error(f"Save recording error: {e}")
        return jsonify({'error': 'Failed to save recording'}), 500

@app.route('/api/location/update', methods=['POST'])
def update_location():
    """
    Update user location
    """
    try:
        data = request.json
        user_id = _get_auth_user_id(data.get('user_id'))
        lat = data.get('lat')
        lng = data.get('lng')
        
        if not all([user_id, lat, lng]):
            return jsonify({'error': 'Missing required fields'}), 400
        
        # Store location update
        location_data = {
            'user_id': user_id,
            'lat': float(lat),
            'lng': float(lng),
            'timestamp': datetime.now(timezone.utc).isoformat()
        }
        
        # Emit location update to connected clients
        socketio.emit('location_update', location_data)
        
        return jsonify(location_data)
        
    except Exception as e:
        logger.error(f"Location update error: {e}")
        return jsonify({'error': 'Location update failed'}), 500

@app.route('/api/user/settings', methods=['GET', 'POST'])
def user_settings():
    """
    Handle user settings and preferences
    """
    if request.method == 'GET':
        user_id = _get_auth_user_id(request.args.get('user_id'))
        if not user_id:
            return jsonify({'error': 'User ID required'}), 400
        
        settings = firebase_service.get_user_settings(user_id)
        if not settings:
            settings = {
                'detection_threshold': 0.5,
                'auto_report': True,
                'notify_contacts': True,
                'voice_activation': True,
                'emergency_number': '911',
                'has_emergency_pin': False,
            }
        
        return jsonify({
            'user_id': user_id,
            **settings,
        })
    
    elif request.method == 'POST':
        try:
            data = request.json
            user_id = _get_auth_user_id(data.get('user_id'))
            
            if not user_id:
                return jsonify({'error': 'User ID required'}), 400
            
            settings_payload = data.get('settings', {})
            updates: Dict[str, Any] = {}
            allowed_keys = {'detection_threshold', 'auto_report', 'notify_contacts', 'voice_activation', 'emergency_number', 'voice_trigger_word', 'voice_trigger_count'}
            for key, value in settings_payload.items():
                if key in allowed_keys:
                    updates[key] = value

            if updates:
                firebase_service.update_user_settings(user_id, updates)

            new_pin = data.get('new_pin')
            remove_pin = data.get('remove_pin', False)
            force_reset = data.get('force_reset', False)
            if new_pin:
                current_settings = firebase_service.get_user_settings(user_id)
                has_pin = current_settings.get('has_emergency_pin', False)
                if has_pin and not force_reset:
                    current_pin = data.get('current_pin')
                    if not current_pin or not firebase_service.verify_emergency_pin(user_id, current_pin):
                        return jsonify({
                            'error': 'Current code verification failed',
                            'has_existing_pin': True,
                            'message': 'A safety code already exists. Enter your current code or use force reset.'
                        }), 403
                if not firebase_service.set_emergency_pin(user_id, new_pin):
                    return jsonify({'error': 'Failed to set emergency code'}), 500

            if remove_pin:
                firebase_service.update_user_settings(user_id, {'emergency_pin_hash': None})

            updated_settings = firebase_service.get_user_settings(user_id)
            
            return jsonify({
                'user_id': user_id,
                'settings': updated_settings,
                'status': 'updated'
            })
            
        except Exception as e:
            logger.error(f"Settings update error: {e}")
            return jsonify({'error': 'Settings update failed'}), 500

@app.route('/api/realtime/start', methods=['POST'])
def start_realtime_monitoring():
    """
    Start real-time audio monitoring session
    """
    try:
        data = request.json
        user_id = _get_auth_user_id(data.get('user_id')) or str(uuid.uuid4())
        threshold = data.get('threshold', 0.5)
        
        # Initialize ML detector
        global ml_detector
        if ml_detector is None:
            ml_detector = get_ml_detector()
        
        return jsonify({
            'status': 'monitoring_started',
            'user_id': user_id,
            'threshold': threshold,
            'timestamp': datetime.now(timezone.utc).isoformat()
        })
        
    except Exception as e:
        logger.error(f"Start monitoring error: {e}")
        return jsonify({'error': 'Failed to start monitoring'}), 500

@app.route('/api/realtime/stop', methods=['POST'])
def stop_realtime_monitoring():
    """
    Stop real-time audio monitoring
    """
    try:
        data = request.json
        user_id = _get_auth_user_id(data.get('user_id'))
        
        return jsonify({
            'status': 'monitoring_stopped',
            'user_id': user_id,
            'timestamp': datetime.now(timezone.utc).isoformat()
        })
            
    except Exception as e:
        logger.error(f"Stop monitoring error: {e}")
        return jsonify({'error': 'Failed to stop monitoring'}), 500

@app.route('/api/realtime/status', methods=['GET'])
def monitor_status():
    """
    Get real-time monitoring status
    """
    global ml_detector
    
    try:
        user_id = _get_auth_user_id(request.args.get('user_id'))
        
        return jsonify({
            'monitoring_active': ml_detector is not None,
            'model_loaded': ml_detector.model is not None if ml_detector else False,
            'user_id': user_id,
            'timestamp': datetime.now(timezone.utc).isoformat()
        })
    
    except Exception as e:
        logger.error(f"Status check error: {e}")
        return jsonify({'error': 'Failed to get status'}), 500

@app.route('/api/emergency/send-alert', methods=['POST'])
def send_emergency_alert():
    """
    Send emergency alert to contacts via SMS
    """
    try:
        data = request.json
        user_id = _get_auth_user_id(data.get('user_id'))
        location = data.get('location', {})
        message_template = data.get('message', 'EMERGENCY ALERT: User needs immediate assistance!')

        # Always fetch contacts from Firebase with original (unmasked) emails for sending
        contacts = []
        if user_id and (firebase_service.initialized or firebase_service.initialize()):
            try:
                contacts = firebase_service.get_emergency_contacts(user_id, include_original_email=True) or []
                logger.info("[req:%s] Loaded %d contacts from Firebase for user %s",
                            getattr(g, 'request_id', '-'), len(contacts), user_id)
            except Exception as e:
                logger.error(f"Failed to load contacts for user {user_id}: {e}")

        # Fallback to request contacts only if Firebase fetch failed
        if not contacts:
            contacts = data.get('contacts') or []
        
        # Check if we have contacts after trying to fetch
        if not contacts:
            logger.warning(f"[req:{getattr(g, 'request_id', '-')}] No emergency contacts found for user {user_id}")
            # Still create incident even without contacts
            # Don't return 400 - continue to log the incident

        # Format location string
        location_str = f"https://maps.google.com/?q={location.get('lat', 0)},{location.get('lng', 0)}"
        
        # Create incident in Firebase history
        incident_id = None
        if firebase_service.initialized or firebase_service.initialize():
            try:
                incident_payload = {
                    'user_id': user_id,
                    'type': 'manual_trigger',
                    'severity': 'CRITICAL',
                    'location': location,
                    'audio_classification': 'Manual Emergency',
                    'audio_confidence': 1.0,
                    'status': 'sent',
                    'message': message_template,
                }
                incident_id = firebase_service.create_emergency_incident(incident_payload)
                logger.info(f"[req:{getattr(g, 'request_id', '-')}] Created manual emergency incident: {incident_id} for user_id={user_id}")
            except Exception as e:
                logger.error(f"Failed to create incident for manual alert: {e}")
        
        # Send SMS alerts to all contacts with phone numbers
        sms_contacts = [c for c in contacts if c.get('phone')]
        sms_sent = 0
        if sms_contacts:
            sms_sent = _send_sms_alerts_to_contacts(sms_contacts, location, alert_type="Manual Trigger")
            logger.info("[req:%s] Manual SMS alerts sent: %d/%d", getattr(g, 'request_id', '-'), sms_sent, len(sms_contacts))

        results = []
        logger.info(
            "[req:%s] Manual alert: contacts=%d, has_location=%s, incident_id=%s",
            getattr(g, 'request_id', '-'),
            len(contacts),
            bool(location),
            incident_id,
        )
        for contact in contacts:
            name = contact.get('name', 'Contact')
            email = contact.get('email')
            phone = contact.get('phone')

            # Email notification
            if email:
                try:
                    subject = "🚨 Emergency Alert - Manual Trigger"
                    message = _compose_emergency_email_message(
                        user_id=user_id,
                        subject=subject,
                        location=location,
                        analysis={'classification': 'Manual Emergency', 'distress_probability': 1.0, 'severity': 'CRITICAL'},
                        incident_id=incident_id,
                        message_template=message_template,
                        note_lines=[
                            "This alert was manually triggered from the emergency button in the app.",
                        ],
                    )
                    email_success = emergency_manager.send_email_notification(email, subject, message)
                    logger.info(
                        "[req:%s] Email to %s -> %s",
                        getattr(g, 'request_id', '-'),
                        email,
                        "sent" if email_success else "failed",
                    )
                except Exception as e:
                    logger.exception("Email send failed for %s", email)
                    email_success = False
                results.append({
                    'name': name,
                    'email': email,
                    'phone': phone,
                    'email_status': 'sent' if email_success else 'failed',
                    'sms_status': 'sent' if phone and phone in [c.get('phone') for c in sms_contacts] else 'no_phone',
                })
            else:
                results.append({
                    'name': name,
                    'email': None,
                    'phone': phone,
                    'email_status': 'skipped_no_email',
                    'sms_status': 'sent' if phone and phone in [c.get('phone') for c in sms_contacts] else 'no_phone',
                })
        
        # Determine response status
        if not contacts:
            status = 'incident_logged_no_contacts'
        elif results:
            status = 'alerts_sent'
        else:
            status = 'no_alerts_sent'
        
        return jsonify({
            'status': status,
            'results': results,
            'incident_id': incident_id,
            'contacts_count': len(contacts),
            'timestamp': datetime.now(timezone.utc).isoformat()
        })
        
    except Exception as e:
        logger.error(f"Send alert error: {e}")
        return jsonify({'error': 'Failed to send alerts'}), 500


@app.route('/api/emergency/confirm', methods=['POST'])
def confirm_emergency_code():
    """
    Confirm emergency by verifying the user's safety code
    """
    try:
        data = request.json or {}
        user_id = _get_auth_user_id(data.get('user_id'))
        incident_id = data.get('incident_id')
        pin_code = data.get('pin_code')

        if not all([user_id, incident_id, pin_code]):
            return jsonify({'error': 'Missing required fields'}), 400

        if not firebase_service.verify_emergency_pin(user_id, pin_code):
            return jsonify({'error': 'Invalid verification code'}), 401

        with pending_lock:
            pending = pending_emergencies.pop(incident_id, None)

        if pending:
            timer = pending.get('timer')
            if timer and timer.is_alive():
                timer.cancel()
        else:
            logger.info(f"Verification attempt for expired incident {incident_id}")
            return jsonify({'status': 'expired', 'message': 'Verification window has expired'}), 409

        firebase_service.update_incident_status(
            incident_id,
            'resolved',
            {
                'verification_cleared_at': datetime.now(timezone.utc),
                'response_sent': False,
            }
        )
        
        # Stop location tracking
        firebase_service.disable_location_tracking(incident_id)
        
        # Send final summary email to contacts
        try:
            contacts = firebase_service.get_emergency_contacts(user_id, include_original_email=True)
            email_contacts = [c for c in contacts if c.get('email')]
            if email_contacts:
                _send_final_summary_email(
                    user_id=user_id,
                    contacts=email_contacts,
                    incident_id=incident_id,
                )
                logger.info(f"Final summary email sent for incident {incident_id}")
        except Exception as e:
            logger.exception("Failed to send final summary email")

        socketio.emit('emergency_resolved', {
            'incident_id': incident_id,
            'user_id': user_id,
            'timestamp': datetime.now(timezone.utc).isoformat(),
        })

        return jsonify({
            'status': 'confirmed',
            'incident_id': incident_id,
            'message': 'Emergency cleared successfully'
        })

    except Exception as e:
        logger.error(f"Emergency confirmation error: {e}")
        return jsonify({'error': 'Failed to confirm emergency'}), 500


def _serialize_incident(incident: Dict) -> Dict:
    def _convert_ts(value):
        try:
            if hasattr(value, 'isoformat'):
                return value.isoformat()
            if hasattr(value, 'to_datetime'):
                return value.to_datetime().isoformat()
        except Exception:
            pass
        return value

    serialized = dict(incident)
    for key in ['timestamp', 'created_at', 'resolved_at', 'updated_at']:
        if key in serialized and serialized[key] is not None:
            serialized[key] = _convert_ts(serialized[key])

    audio_data = serialized.get('audio_data') or {}
    if isinstance(audio_data, dict):
        confidence = audio_data.get('confidence')
        if isinstance(confidence, (int, float, str)):
            try:
                audio_data['confidence'] = float(confidence)
            except ValueError:
                audio_data['confidence'] = 0.0
        serialized['audio_data'] = audio_data

    return serialized


@app.route('/api/history', methods=['GET', 'POST'])
def emergency_history():
    if request.method == 'GET':
        user_id = _get_auth_user_id(request.args.get('user_id'))
        logger.info(f"[req:{getattr(g, 'request_id', '-')}] GET /api/history user_id={user_id}")
        
        if not user_id:
            logger.warning(f"[req:{getattr(g, 'request_id', '-')}] No user_id found in token or query params")
            return jsonify({'error': 'User ID required'}), 400

        if not (firebase_service.initialized or firebase_service.initialize()):
            return jsonify({'error': 'History service unavailable'}), 503

        incidents = firebase_service.get_user_incidents(user_id)
        logger.info(f"[req:{getattr(g, 'request_id', '-')}] Found {len(incidents)} incidents for user {user_id}")
        serialized = [_serialize_incident(incident) for incident in incidents]
        return jsonify({'user_id': user_id, 'incidents': serialized})

    try:
        data = request.json or {}
        user_id = _get_auth_user_id(data.get('user_id'))
        if not user_id:
            return jsonify({'error': 'User ID required'}), 400

        if not (firebase_service.initialized or firebase_service.initialize()):
            return jsonify({'error': 'History service unavailable'}), 503

        incident_payload = {
            'user_id': user_id,
            'type': data.get('type', 'manual_trigger'),
            'severity': data.get('severity', 'unknown'),
            'location': data.get('location', {}),
            'audio_recording_url': data.get('audio_recording_url'),
            'audio_classification': data.get('audio_classification'),
            'audio_confidence': data.get('audio_confidence', 0.0)
        }

        incident_id = firebase_service.create_emergency_incident(incident_payload)
        if not incident_id:
            return jsonify({'error': 'Failed to create incident'}), 500

        return jsonify({
            'status': 'created',
            'incident_id': incident_id,
            'timestamp': datetime.now(timezone.utc).isoformat()
        })

    except Exception as e:
        logger.error(f"History creation error: {e}")
        return jsonify({'error': 'Failed to create history entry'}), 500

@app.route('/api/emergency/contacts', methods=['GET', 'POST'])
def emergency_contacts():
    """
    Manage emergency contacts
    """
    if request.method == 'GET':
        user_id = _get_auth_user_id(request.args.get('user_id'))
        if not user_id:
            return jsonify({'error': 'User ID required'}), 400

        contacts = firebase_service.get_emergency_contacts(user_id)
        return jsonify({
            'user_id': user_id,
            'contacts': contacts,
        })
    
    elif request.method == 'POST':
        try:
            data = request.json
            user_id = _get_auth_user_id(data.get('user_id'))
            action = data.get('action', 'add')
            
            if not user_id:
                return jsonify({'error': 'User ID required'}), 400

            if action == 'delete':
                contact_id = data.get('contact_id')
                if not contact_id:
                    return jsonify({'error': 'Contact ID required'}), 400
                # Get contacts with original emails to preserve them when saving
                contacts = firebase_service.get_emergency_contacts(user_id, include_original_email=True)
                updated_contacts = [c for c in contacts if c.get('id') != contact_id]
                firebase_service.save_emergency_contacts(user_id, updated_contacts)
                return jsonify({
                    'status': 'contact_deleted',
                    'contact_id': contact_id,
                    'user_id': user_id
                })

            contact = data.get('contact')
            if not contact:
                return jsonify({'error': 'Contact payload required'}), 400

            if action == 'update':
                contact_id = contact.get('id')
                if not contact_id:
                    return jsonify({'error': 'Contact ID required for update'}), 400
                # Get contacts with original emails to preserve them when saving
                contacts = firebase_service.get_emergency_contacts(user_id, include_original_email=True)
                remaining = [c for c in contacts if c.get('id') != contact_id]
                contact['id'] = contact_id
                contact['updated_at'] = datetime.now(timezone.utc)
                # If email is provided in update, preserve it as original_email
                if 'email' in contact and contact['email']:
                    contact['email_original'] = contact['email']
                remaining.append(contact)
                firebase_service.save_emergency_contacts(user_id, remaining)
                return jsonify({
                    'status': 'contact_updated',
                    'contact_id': contact_id,
                    'user_id': user_id
                })

            # Default add behavior
            contact_id = firebase_service.add_emergency_contact(user_id, contact)
            if not contact_id:
                return jsonify({'error': 'Failed to save contact'}), 500
            
            return jsonify({
                'status': 'contact_saved',
                'contact_id': contact_id,
                'user_id': user_id
            })
            
        except Exception as e:
            logger.error(f"Contact save error: {e}")
            return jsonify({'error': 'Failed to save contact'}), 500

@app.route('/api/emergency/location-update', methods=['POST'])
def update_emergency_location():
    """
    Update live location for an active emergency incident
    
    Expected JSON payload:
    {
        "incident_id": "incident_123",
        "location": {
            "lat": 37.7749,
            "lng": -122.4194,
            "accuracy": 10.5,
            "timestamp": "2026-01-17T10:20:00Z"
        }
    }
    """
    try:
        data = request.json
        user_id = _get_auth_user_id(data.get('user_id'))
        incident_id = data.get('incident_id')
        location = data.get('location', {})
        
        if not incident_id or not location:
            return jsonify({'error': 'Missing incident_id or location'}), 400
        
        # Validate location data
        if not all(k in location for k in ['lat', 'lng']):
            return jsonify({'error': 'Location must include lat and lng'}), 400
        
        # Add location update to Firebase
        if firebase_service.initialized or firebase_service.initialize():
            success = firebase_service.add_location_update(incident_id, location)
            
            if success:
                # Broadcast location update via Socket.IO to all connected clients
                socketio.emit('location_update', {
                    'incident_id': incident_id,
                    'location': location,
                    'timestamp': location.get('timestamp') or datetime.now(timezone.utc).isoformat()
                }, room=f'incident_{incident_id}')
                
                logger.info(f"[req:{getattr(g, 'request_id', '-')}] Location update for incident {incident_id}: lat={location.get('lat')}, lng={location.get('lng')}")
                
                return jsonify({
                    'status': 'success',
                    'incident_id': incident_id,
                    'location': location,
                    'timestamp': datetime.now(timezone.utc).isoformat()
                })
            else:
                return jsonify({'error': 'Failed to update location'}), 500
        else:
            return jsonify({'error': 'Firebase service not available'}), 503
            
    except Exception as e:
        logger.error(f"Location update error: {e}")
        return jsonify({'error': 'Failed to update location'}), 500

@app.route('/api/emergency/location-history/<incident_id>', methods=['GET'])
def get_emergency_location_history(incident_id: str):
    """
    Get location history for an emergency incident
    
    Returns:
    {
        "incident_id": "incident_123",
        "initial_location": {...},
        "current_location": {...},
        "location_updates": [...],
        "total_points": 50,
        "total_distance_km": 2.5
    }
    """
    try:
        user_id = _get_auth_user_id(request.args.get('user_id'))
        
        if not incident_id:
            return jsonify({'error': 'Missing incident_id'}), 400
        
        # Get location history from Firebase
        if firebase_service.initialized or firebase_service.initialize():
            history = firebase_service.get_location_history(incident_id)
            
            if history:
                logger.info(f"[req:{getattr(g, 'request_id', '-')}] Retrieved location history for incident {incident_id}: {history.get('total_points')} points")
                return jsonify(history)
            else:
                return jsonify({'error': 'Incident not found or no location history'}), 404
        else:
            return jsonify({'error': 'Firebase service not available'}), 503
            
    except Exception as e:
        logger.error(f"Location history error: {e}")
        return jsonify({'error': 'Failed to get location history'}), 500

@app.route('/api/emergency/start-tracking', methods=['POST'])
def start_location_tracking():
    """
    Start live location tracking for an emergency incident
    
    Expected JSON payload:
    {
        "incident_id": "incident_123"
    }
    """
    try:
        data = request.json
        user_id = _get_auth_user_id(data.get('user_id'))
        incident_id = data.get('incident_id')
        
        if not incident_id:
            return jsonify({'error': 'Missing incident_id'}), 400
        
        # Enable location tracking in Firebase
        if firebase_service.initialized or firebase_service.initialize():
            success = firebase_service.enable_location_tracking(incident_id)
            
            if success:
                logger.info(f"[req:{getattr(g, 'request_id', '-')}] Location tracking started for incident {incident_id}")
                
                return jsonify({
                    'status': 'tracking_started',
                    'incident_id': incident_id,
                    'update_interval_seconds': 10,
                    'timestamp': datetime.now(timezone.utc).isoformat()
                })
            else:
                return jsonify({'error': 'Failed to start tracking'}), 500
        else:
            return jsonify({'error': 'Firebase service not available'}), 503
            
    except Exception as e:
        logger.error(f"Start tracking error: {e}")
        return jsonify({'error': 'Failed to start tracking'}), 500

@app.route('/api/emergency/stop-tracking', methods=['POST'])
def stop_location_tracking():
    """
    Stop live location tracking for an emergency incident
    
    Expected JSON payload:
    {
        "incident_id": "incident_123"
    }
    """
    try:
        data = request.json
        user_id = _get_auth_user_id(data.get('user_id'))
        incident_id = data.get('incident_id')
        
        if not incident_id:
            return jsonify({'error': 'Missing incident_id'}), 400
        
        # Disable location tracking in Firebase
        if firebase_service.initialized or firebase_service.initialize():
            success = firebase_service.disable_location_tracking(incident_id)
            
            if success:
                logger.info(f"[req:{getattr(g, 'request_id', '-')}] Location tracking stopped for incident {incident_id}")
                
                return jsonify({
                    'status': 'tracking_stopped',
                    'incident_id': incident_id,
                    'timestamp': datetime.now(timezone.utc).isoformat()
                })
            else:
                return jsonify({'error': 'Failed to stop tracking'}), 500
        else:
            return jsonify({'error': 'Firebase service not available'}), 503
            
    except Exception as e:
        logger.error(f"Stop tracking error: {e}")
        return jsonify({'error': 'Failed to stop tracking'}), 500

# WebSocket events for real-time communication
@socketio.on('connect')
def handle_connect():
    logger.info(f"Client connected: {request.sid}")
    emit('connection_status', {'status': 'connected'})

@socketio.on('disconnect')
def handle_disconnect():
    logger.info(f"Client disconnected: {request.sid}")

# Error handlers
@app.errorhandler(404)
def not_found(error):
    return jsonify({'error': 'Endpoint not found'}), 404

@app.errorhandler(500)
def internal_error(error):
    return jsonify({'error': 'Internal server error'}), 500

if __name__ == '__main__':
    # Create recordings directory
    os.makedirs('recordings', exist_ok=True)
    
    # Load environment variables
    from dotenv import load_dotenv
    load_dotenv()
    
    # Run the application
    logger.info("Starting Critical Situation Detection API server")
    socketio.run(app, debug=True, host='0.0.0.0', port=int(os.getenv('PORT', 5000)), allow_unsafe_werkzeug=True)


