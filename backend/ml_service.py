"""
ML Service for Distress Detection
Handles model loading and audio inference
"""

import numpy as np
import tensorflow as tf
import librosa
import base64
import io
from pathlib import Path
import logging
from typing import Tuple, Dict, Optional

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)


class MLDistressDetector:
    """Machine Learning service for distress detection"""
    
    def __init__(self, model_path: str = None):
        """
        Initialize ML detector
        
        Args:
            model_path: Path to trained model file
        """
        self.model = None
        self.sample_rate = 22050
        self.duration = 3.0
        self.sequence_length = int(self.sample_rate * self.duration)
        
        if model_path and Path(model_path).exists():
            self.load_model(model_path)
        else:
            logger.warning(f"Model not found at {model_path}, will need to load later")
    
    def load_model(self, model_path: str) -> bool:
        """
        Load trained model
        
        Args:
            model_path: Path to model file (.h5 or .keras)
            
        Returns:
            True if successful
        """
        try:
            self.model = tf.keras.models.load_model(model_path)
            logger.info(f"Model loaded successfully from {model_path}")
            return True
        except Exception as e:
            logger.error(f"Failed to load model: {e}")
            return False
    
    def preprocess_audio(self, audio_data: bytes) -> Optional[np.ndarray]:
        """
        Preprocess audio data for model input
        
        Args:
            audio_data: Raw audio bytes
            
        Returns:
            Preprocessed audio array or None if failed
        """
        try:
            # Try loading as audio file first (WAV, MP3, etc.)
            try:
                audio, sr = librosa.load(io.BytesIO(audio_data), sr=self.sample_rate)
                logger.info(f"Loaded audio file: {len(audio)} samples at {sr} Hz")
            except Exception:
                # If that fails, treat as raw bytes and convert directly to float array
                logger.info(f"Treating {len(audio_data)} bytes as raw audio data")
                audio = np.frombuffer(audio_data, dtype=np.uint8).astype(np.float32)
                # Normalize from 0-255 to -1 to 1
                audio = (audio - 128.0) / 128.0
            
            # Ensure correct length
            if len(audio) > self.sequence_length:
                audio = audio[:self.sequence_length]
            else:
                audio = np.pad(audio, (0, self.sequence_length - len(audio)), mode='constant')
            
            # Normalize
            if np.max(np.abs(audio)) > 0:
                audio = audio / np.max(np.abs(audio))
            
            # Reshape for model input (1, sequence_length, 1)
            audio = audio.reshape(1, self.sequence_length, 1)
            
            logger.info(f"Preprocessed audio shape: {audio.shape}, dtype: {audio.dtype}")
            return audio.astype(np.float32)
            
        except Exception as e:
            logger.error(f"Audio preprocessing failed: {e}")
            return None
    
    def preprocess_audio_base64(self, audio_base64: str) -> Optional[np.ndarray]:
        """
        Preprocess base64 encoded audio
        
        Args:
            audio_base64: Base64 encoded audio string
            
        Returns:
            Preprocessed audio array or None if failed
        """
        try:
            # Decode base64
            audio_bytes = base64.b64decode(audio_base64)
            return self.preprocess_audio(audio_bytes)
        except Exception as e:
            logger.error(f"Base64 decoding failed: {e}")
            return None
    
    def predict(self, audio_array: np.ndarray, threshold: float = 0.7) -> Tuple[float, str, Dict]:
        """
        Predict distress probability
        
        Args:
            audio_array: Preprocessed audio array
            threshold: Detection threshold (default 0.7 = 70% to reduce false positives)
            
        Returns:
            Tuple of (probability, classification, metadata)
        """
        if self.model is None:
            logger.error("Model not loaded")
            return 0.0, "error", {"error": "Model not loaded"}
        
        try:
            # Make prediction
            prediction = self.model.predict(audio_array, verbose=0)
            probability = float(prediction[0][0])
            
            # Classification with configurable threshold (higher threshold = less sensitive)
            # Threshold levels:
            # - >= 0.8: High distress (CRITICAL)
            # - >= threshold (default 0.7): Distress (MEDIUM)
            # - >= 0.6: Potential distress (LOW - monitor only)
            # - < 0.6: Normal
            if probability >= 0.8:
                classification = "distress"
                severity = "high"
            elif probability >= threshold:
                classification = "distress"
                severity = "medium"
            elif probability >= 0.6:
                classification = "potential_distress"
                severity = "low"
            else:
                classification = "normal"
                severity = "low"
            
            metadata = {
                "probability": probability,
                "classification": classification,
                "severity": severity,
                "confidence": abs(probability - threshold) * (1.0 / (1.0 - threshold)) if probability >= threshold else abs(probability - threshold) * (1.0 / threshold),
                "threshold": threshold
            }
            
            return probability, classification, metadata
            
        except Exception as e:
            logger.error(f"Prediction failed: {e}")
            return 0.0, "error", {"error": str(e)}
    
    def analyze_audio(self, audio_data: bytes, threshold: float = 0.7) -> Dict:
        """
        Complete audio analysis pipeline
        
        Args:
            audio_data: Raw audio bytes
            threshold: Detection threshold (default 0.7 = 70% to reduce false positives)
            
        Returns:
            Analysis results dictionary
        """
        # Preprocess
        audio_array = self.preprocess_audio(audio_data)
        
        if audio_array is None:
            return {
                "success": False,
                "error": "Audio preprocessing failed"
            }
        
        # Predict with configurable threshold
        probability, classification, metadata = self.predict(audio_array, threshold=threshold)
        
        # Critical only if above threshold AND classification is distress (not potential)
        is_critical = probability >= threshold and classification == "distress"
        
        return {
            "success": True,
            "distress_probability": probability,
            "classification": classification,
            "severity": metadata.get("severity"),
            "confidence": metadata.get("confidence"),
            "critical": is_critical,
            "threshold": threshold,
            "metadata": metadata
        }
    
    def extract_audio_features(self, audio_bytes: bytes) -> Dict:
        """
        Extract acoustic features from raw audio for multi-feature scoring.
        These features supplement the ML prediction to reduce false positives.

        Returns:
            Dict with energy, duration, high_freq_ratio, is_sustained
        """
        try:
            audio, sr = librosa.load(io.BytesIO(audio_bytes), sr=self.sample_rate)

            # RMS energy (loudness)
            rms = librosa.feature.rms(y=audio)[0]
            mean_energy = float(np.mean(rms))
            max_energy = float(np.max(rms))

            # Duration of non-silent segments
            non_silent = librosa.effects.split(audio, top_db=30)
            active_duration = sum((end - start) for start, end in non_silent) / sr if len(non_silent) > 0 else 0.0

            # High-frequency ratio (distress sounds like screams are high-pitched)
            stft = np.abs(librosa.stft(audio))
            freqs = librosa.fft_frequencies(sr=sr)
            high_freq_mask = freqs >= 2000  # above 2kHz
            high_freq_energy = float(np.mean(stft[high_freq_mask, :])) if np.any(high_freq_mask) else 0.0
            total_energy = float(np.mean(stft)) if np.mean(stft) > 0 else 1e-10
            high_freq_ratio = high_freq_energy / total_energy

            # Is the sound sustained (>1.5 seconds of active audio)?
            is_sustained = active_duration >= 1.5

            return {
                "mean_energy": float(mean_energy),
                "max_energy": float(max_energy),
                "active_duration": round(float(active_duration), 2),
                "high_freq_ratio": round(float(high_freq_ratio), 3),
                "is_sustained": bool(is_sustained),
            }
        except Exception as e:
            logger.warning(f"Feature extraction failed (non-fatal): {e}")
            return {
                "mean_energy": 0.0,
                "max_energy": 0.0,
                "active_duration": 0.0,
                "high_freq_ratio": 0.0,
                "is_sustained": False,
            }

    def two_stage_verify(self, ml_probability: float, features: Dict, threshold: float) -> Dict:
        """
        Stage 2 verification: Rule-based checks on acoustic features.
        Returns adjusted score and whether verification passed.
        """
        checks_passed = 0
        checks_total = 4
        reasons = []

        # Check 1: Audio energy above baseline (not a quiet/accidental sound)
        energy_ok = features["mean_energy"] >= 0.01
        if energy_ok:
            checks_passed += 1
        else:
            reasons.append("audio_too_quiet")

        # Check 2: Active audio duration > 1.5 seconds
        duration_ok = features["active_duration"] >= 1.5
        if duration_ok:
            checks_passed += 1
        else:
            reasons.append("too_short")

        # Check 3: High-frequency content (distress sounds are typically high-pitched)
        freq_ok = features["high_freq_ratio"] >= 0.15
        if freq_ok:
            checks_passed += 1
        else:
            reasons.append("low_frequency_content")

        # Check 4: Sound is sustained (not a single click/tap)
        if features["is_sustained"]:
            checks_passed += 1
        else:
            reasons.append("not_sustained")

        verification_score = checks_passed / checks_total

        # Multi-feature adjusted score:
        # ML probability weighted 60%, acoustic verification 40%
        adjusted_score = (ml_probability * 0.6) + (verification_score * 0.4)

        # Verification passes if at least 2 of 4 checks pass AND adjusted score >= threshold
        passed = checks_passed >= 2 and adjusted_score >= threshold

        return {
            "adjusted_score": round(adjusted_score, 4),
            "verification_score": round(verification_score, 2),
            "checks_passed": checks_passed,
            "checks_total": checks_total,
            "passed": passed,
            "failed_reasons": reasons,
        }

    def analyze_audio_base64(self, audio_base64: str, threshold: float = 0.7) -> Dict:
        """
        Complete audio analysis from base64 string with multi-feature scoring
        and two-stage verification.

        Args:
            audio_base64: Base64 encoded audio
            threshold: Detection threshold (default 0.7 = 70% to reduce false positives)

        Returns:
            Analysis results dictionary
        """
        try:
            audio_bytes = base64.b64decode(audio_base64)
        except Exception as e:
            return {"success": False, "error": f"Base64 decoding failed: {e}"}

        # Stage 1: ML Model prediction
        audio_array = self.preprocess_audio(audio_bytes)
        if audio_array is None:
            return {"success": False, "error": "Audio preprocessing failed"}

        probability, classification, metadata = self.predict(audio_array, threshold=threshold)

        # Extract acoustic features for Stage 2
        features = self.extract_audio_features(audio_bytes)

        # Stage 2: Two-stage verification (rule-based)
        verification = self.two_stage_verify(probability, features, threshold)

        # Final decision: ML says critical AND Stage 2 verification passes
        ml_says_critical = probability >= threshold and classification == "distress"
        is_critical = ml_says_critical and verification["passed"]

        # If ML says critical but verification fails, downgrade
        if ml_says_critical and not verification["passed"]:
            classification = "potential_distress"
            logger.info(
                f"Stage 2 DOWNGRADED: ML prob={probability:.3f} but verification failed "
                f"({verification['checks_passed']}/{verification['checks_total']} checks, "
                f"reasons={verification['failed_reasons']})"
            )

        return {
            "success": True,
            "distress_probability": probability,
            "adjusted_score": verification["adjusted_score"],
            "classification": classification,
            "severity": metadata.get("severity"),
            "confidence": metadata.get("confidence"),
            "critical": is_critical,
            "threshold": threshold,
            "metadata": metadata,
            "audio_features": features,
            "verification": verification,
        }


# Global ML detector instance
ml_detector = None

def get_ml_detector(model_path: str = "../ml_model/saved_models/best_model.h5") -> MLDistressDetector:
    """
    Get or create ML detector singleton
    
    Args:
        model_path: Path to trained model
        
    Returns:
        MLDistressDetector instance
    """
    global ml_detector
    
    if ml_detector is None:
        ml_detector = MLDistressDetector(model_path)
    
    return ml_detector

