"""
Audio Processing Module for Critical Situation Detection
Handles real-time audio capture, preprocessing, and feature extraction
"""

import numpy as np
import librosa
import pyaudio
import soundfile as sf
from typing import Tuple, Optional
import logging

class AudioProcessor:
    """
    Real-time audio processing for distress signal detection
    """
    
    def __init__(self, sample_rate: int = 22050, frame_length: int = 2048, hop_length: int = 512):
        """
        Initialize audio processor
        
        Args:
            sample_rate: Audio sample rate in Hz
            frame_length: Number of samples in each frame
            hop_length: Number of samples between frames
        """
        self.sample_rate = sample_rate
        self.frame_length = frame_length
        self.hop_length = hop_length
        self.channels = 1  # Mono audio
        
        # Initialize PyAudio
        self.audio_stream = None
        self.format = pyaudio.paFloat32
        
        logging.basicConfig(level=logging.INFO)
        self.logger = logging.getLogger(__name__)
    
    def start_audio_stream(self) -> None:
        """Start audio stream for real-time capture"""
        try:
            pya = pyaudio.PyAudio()
            self.audio_stream = pya.open(
                format=self.format,
                channels=self.channels,
                rate=self.sample_rate,
                input=True,
                frames_per_buffer=self.hop_length,
                stream_callback=self._audio_callback
            )
            self.audio_stream.start_stream()
            self.logger.info("Audio stream started successfully")
        except Exception as e:
            self.logger.error(f"Failed to start audio stream: {e}")
            raise
    
    def _audio_callback(self, in_data, frame_count, time_info, status):
        """Callback function for audio processing"""
        return (in_data, pyaudio.paContinue)
    
    def stop_audio_stream(self) -> None:
        """Stop the audio stream"""
        if self.audio_stream:
            self.audio_stream.stop_stream()
            self.audio_stream.close()
            self.audio_stream = None
            self.logger.info("Audio stream stopped")
    
    def capture_audio_chunk(self, duration: float = 3.0) -> np.ndarray:
        """
        Capture audio chunk for analysis
        
        Args:
            duration: Duration to record in seconds
            
        Returns:
            numpy array of audio samples
        """
        try:
            frames_needed = int(self.sample_rate * duration / self.hop_length)
            frames = []
            
            if not self.audio_stream:
                self.start_audio_stream()
            
            for _ in range(frames_needed):
                data = self.audio_stream.read(self.hop_length, exception_on_overflow=False)
                frames.append(data)
            
            # Convert bytes to numpy array
            audio_data = b''.join(frames)
            audio_array = np.frombuffer(audio_data, dtype=np.float32)
            
            return audio_array
            
        except Exception as e:
            self.logger.error(f"Error capturing audio chunk: {e}")
            return np.array([])
    
    def preprocess_audio(self, audio: np.ndarray) -> np.ndarray:
        """
        Preprocess audio signal for ML model
        
        Args:
            audio: Raw audio data
            
        Returns:
            Preprocessed audio data
        """
        # Convert to mono if needed
        if len(audio.shape) > 1:
            audio = librosa.to_mono(audio)
        
        # Trim silence
        audio = librosa.effects.trim(audio, top_db=20)[0]
        
        # Apply noise reduction (basic implementation)
        audio = librosa.effects.preemphasis(audio)
        
        return audio
    
    def extract_features(self, audio: np.ndarray) -> dict:
        """
        Extract features from audio signal
        
        Args:
            audio: Preprocessed audio data
            
        Returns:
            Dictionary containing extracted features
        """
        features = {}
        
        try:
            # MFCC features
            mfcc = librosa.feature.mfcc(
                y=audio,
                sr=self.sample_rate,
                n_mfcc=13,
                n_fft=self.frame_length,
                hop_length=self.hop_length
            )
            features['mfcc'] = mfcc
            
            # Spectral features
            spectral_centroids = librosa.feature.spectral_centroid(
                y=audio,
                sr=self.sample_rate,
                n_fft=self.frame_length,
                hop_length=self.hop_length
            )
            features['spectral_centroid'] = spectral_centroids
            
            # Zero crossing rate
            zcr = librosa.feature.zero_crossing_rate(
                audio,
                frame_length=self.frame_length,
                hop_length=self.hop_length
            )
            features['zero_crossing_rate'] = zcr
            
            # Root mean square energy
            rms = librosa.feature.rms(
                y=audio,
                frame_length=self.frame_length,
                hop_length=self.hop_length
            )
            features['rms'] = rms
            
            # Spectral rolloff
            spectral_rolloff = librosa.feature.spectral_rolloff(
                y=audio,
                sr=self.sample_rate,
                n_fft=self.frame_length,
                hop_length=self.hop_length
            )
            features['spectral_rolloff'] = spectral_rolloff
            
            # Spectral bandwidth
            spectral_bandwidth = librosa.feature.spectral_bandwidth(
                y=audio,
                sr=self.sample_rate,
                n_fft=self.frame_length,
                hop_length=self.hop_length
            )
            features['spectral_bandwidth'] = spectral_bandwidth
            
            # Chroma features
            chroma = librosa.feature.chroma_stft(
                y=audio,
                sr=self.sample_rate,
                n_fft=self.frame_length,
                hop_length=self.hop_length
            )
            features['chroma'] = chroma
            
            # Mel-frequency spectrogram
            mel_spec = librosa.feature.melspectrogram(
                y=audio,
                sr=self.sample_rate,
                n_fft=self.frame_length,
                hop_length=self.hop_length
            )
            features['melspectrogram'] = librosa.power_to_db(mel_spec)
            
        except Exception as e:
            self.logger.error(f"Error extracting audio features: {e}")
            # Return empty features if extraction fails
            features = {
                'mfcc': np.array([]),
                'spectral_centroid': np.array([]),
                'zero_crossing_rate': np.array([]),
                'rms': np.array([]),
                'spectral_rolloff': np.array([]),
                'spectral_bandwidth': np.array([]),
                'chroma': np.array([]),
                'melspectrogram': np.array([])
            }
        
        return features
    
    def detect_silence(self, audio: np.ndarray, threshold: float = 0.01) -> bool:
        """
        Detect if audio contains silence
        
        Args:
            audio: Audio data
            threshold: Silence threshold
            
        Returns:
            True if audio is silent, False otherwise
        """
        rms = np.sqrt(np.mean(audio**2))
        return rms < threshold
    
    def normalize_audio(self, audio: np.ndarray) -> np.ndarray:
        """
        Normalize audio signal
        
        Args:
            audio: Audio data
            
        Returns:
            Normalized audio data
        """
        # Avoid division by zero
        max_val = np.max(np.abs(audio))
        if max_val > 0:
            return audio / max_val
        return audio


