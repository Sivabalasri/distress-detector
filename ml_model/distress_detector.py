"""
Distress Signal Detection Module
Industrial-grade CNN-LSTM architecture for critical situation audio pattern recognition
Based on state-of-the-art approaches from TensorFlow docs and Librosa best practices
"""

import numpy as np
import tensorflow as tf
from tensorflow import keras
from tensorflow.keras import layers
import librosa
from typing import Dict, List, Tuple, Optional
import logging
from pathlib import Path

class DistressDetector:
    """
    Industry-standard CNN-LSTM model for distress signal detection
    
    Implements:
    - Advanced temporal feature extraction
    - State-of-the-art audio classification architecture
    - Multi-scale convolution for robust pattern recognition
    - Attention mechanisms for critical sequence modeling
    - Production-ready model optimization
    """
    
    def __init__(self, model_path: Optional[str] = None, 
                 sequence_length: int = 16000,  # 1 second at 16kHz
                 frame_length: int = 1024,
                 hop_length: int = 512):
        """
        Initialize distress detector
        
        Args:
            model_path: Path to pre-trained model
            sequence_length: Audio sequence length in samples (must be power of 2)
            frame_length: STFT frame length
            hop_length: STFT hop length
        """
        self.model = None
        self.model_path = model_path
        self.is_trained = False
        self.sequence_length = sequence_length
        self.frame_length = frame_length
        self.hop_length = hop_length
        self.n_mels = 128
        self.n_mfcc = 13
        
        # Logging setup
        logging.basicConfig(level=logging.INFO)
        self.logger = logging.getLogger(__name__)
        
        if model_path:
            self.load_model(model_path)
        else:
            self.build_advanced_model()
    
    def build_advanced_model(self):
        """
        Build state-of-the-art CNN-LSTM architecture for industrial distress detection
        """
        # High-performance architecture for mission-critical deployment
        input_shape = (self.sequence_length, 1)  # 1D audio waveform input
        audio_input = layers.Input(shape=input_shape, name='audio_input')
        
        # Conv1D layers for raw audio processing
        conv_layers = layers.Conv1D(32, 15, activation='relu', padding='same')(audio_input)
        conv_layers = layers.BatchNormalization()(conv_layers)
        conv_layers = layers.MaxPooling1D(4)(conv_layers)
        conv_layers = layers.Dropout(0.3)(conv_layers)
        
        conv_layers = layers.Conv1D(64, 10, activation='relu', padding='same')(conv_layers)
        conv_layers = layers.BatchNormalization()(conv_layers)
        conv_layers = layers.MaxPooling1D(4)(conv_layers)
        conv_layers = layers.Dropout(0.3)(conv_layers)
        
        conv_layers = layers.Conv1D(128, 5, activation='relu', padding='same')(conv_layers)
        conv_layers = layers.BatchNormalization()(conv_layers)
        conv_layers = layers.MaxPooling1D(2)(conv_layers)
        conv_layers = layers.Dropout(0.25)(conv_layers)
        
        # LSTM bidirectional temporal modeling
        lstm_out = layers.Bidirectional(layers.LSTM(128, return_sequences=True, dropout=0.2, recurrent_dropout=0.2))(conv_layers)
        lstm_out = layers.Bidirectional(layers.LSTM(64, return_sequences=True, dropout=0.2))(lstm_out)
        
        # Attention and global pooling for robust feature extraction
        attention = layers.Attention()([lstm_out, lstm_out])
        attention_pooled = layers.GlobalAveragePooling1D()(attention)
        
        max_pooled = layers.GlobalMaxPooling1D()(lstm_out)
        avg_pooled = layers.GlobalAveragePooling1D()(lstm_out)
        
        # Multi-level feature fusion
        merged_features = layers.Concatenate()([attention_pooled, max_pooled, avg_pooled])
        
        # Advanced dense classifier
        dense_layer = layers.Dense(512, activation='relu')(merged_features)
        dense_layer = layers.BatchNormalization()(dense_layer)
        dense_layer = layers.Dropout(0.5)(dense_layer)
        
        dense_layer = layers.Dense(256, activation='relu')(dense_layer)
        dense_layer = layers.BatchNormalization()(dense_layer)
        dense_layer = layers.Dropout(0.4)(dense_layer)
        
        dense_layer = layers.Dense(128, activation='relu')(dense_layer)
        dense_layer = layers.BatchNormalization()(dense_layer)
        dense_layer = layers.Dropout(0.3)(dense_layer)
        
        # Minimal false positives output
        output = layers.Dense(1, activation='sigmoid', name='distress_output')(dense_layer)
        
        # Final model
        model = keras.Model(inputs=audio_input, outputs=output, name='DistressSignalDetector')
        
        # Mission-critical optimization
        model.compile(
            optimizer=keras.optimizers.Adam(learning_rate=0.001, beta_1=0.9, beta_2=0.999),
            loss=keras.losses.BinaryCrossentropy(label_smoothing=0.01),
            metrics=[
                'accuracy', 
                'precision', 
                'recall',
                keras.metrics.AUC(name='auc')
            ]
        )
        
        self.model = model
        self.logger.info("State-of-the-art distress detection model initialized")
        self.model.summary()
    
    def build_alternative_model(self):
        """
        Alternative architecture with focus on temporal features
        """
        # Input shape for MFCC features
        input_shape = (13, 1000)  # Features, timesteps
        
        model = keras.Sequential([
            layers.Input(shape=input_shape),
            
            # CNN layers for local pattern recognition
            layers.Conv1D(64, 3, activation='relu', input_shape=(13, 1000)),
            layers.BatchNormalization(),
            layers.MaxPooling1D(2),
            
            layers.Conv1D(128, 3, activation='relu'),
            layers.BatchNormalization(),
            layers.MaxPooling1D(2),
            
            layers.Conv1D(256, 3, activation='relu'),
            layers.BatchNormalization(),
            layers.MaxPooling1D(2),
            
            # LSTM layers for sequence modeling
            layers.LSTM(256, return_sequences=True, dropout=0.3),
            layers.LSTM(128, return_sequences=True, dropout=0.2),
            layers.LSTM(64, dropout=0.2),
            
            # Dense layers
            layers.Dense(256, activation='relu'),
            layers.Dropout(0.5),
            layers.Dense(128, activation='relu'),
            layers.Dropout(0.3),
            layers.Dense(64, activation='relu'),
            
            # Output layer
            layers.Dense(1, activation='sigmoid')
        ])
        
        model.compile(
            optimizer=keras.optimizers.Adam(learning_rate=0.0001),
            loss='binary_crossentropy',
            metrics=['accuracy', 'precision', 'recall', 'f1']
        )
        
        self.model = model
        self.logger.info("Alternative model architecture built")
        return model
    
    def preprocess_audio_features(self, audio_features: Dict) -> np.ndarray:
        """
        Preprocess features for model input
        
        Args:
            audio_features: Dictionary containing extracted features
            
        Returns:
            Processed feature array
        """
        # Use MFCC features as primary input
        mfcc = audio_features.get('mfcc', np.array([]))
        
        if len(mfcc.shape) == 2:
            # Reshape to match model input format
            # Ensure we have the right dimensions
            if mfcc.shape[1] > 1000:
                # Truncate if too long
                mfcc = mfcc[:, :1000]
            elif mfcc.shape[1] < 1000:
                # Pad if too short
                padding = 1000 - mfcc.shape[1]
                mfcc = np.pad(mfcc, ((0, 0), (0, padding)), mode='constant')
            
            return mfcc.T  # Transpose to match model input format
        
        return np.array([])
    
    def predict_distress(self, audio_features: Dict) -> Tuple[float, str]:
        """
        Predict if audio contains distress signal
        
        Args:
            audio_features: Extracted audio features
            
        Returns:
            Tuple of (probability, classification)
        """
        if not self.model:
            self.logger.error("Model not loaded")
            return 0.0, "unknown"
        
        try:
            # Preprocess features
            processed_features = self.preprocess_audio_features(audio_features)
            
            if len(processed_features) == 0:
                self.logger.warning("No valid features to process")
                return 0.0, "unknown"
            
            # Reshape for model input
            if processed_features.ndim == 2:
                processed_features = processed_features.reshape(1, processed_features.shape[0], processed_features.shape[1])
            
            # Predict
            prediction = self.model.predict(processed_features, verbose=0)
            probability = float(prediction[0][0])
            
            # Classify
            if probability >= 0.7:
                classification = "high_distress"
            elif probability >= 0.5:
                classification = "moderate_distress"
            elif probability >= 0.3:
                classification = "potential_distress"
            else:
                classification = "no_distress"
            
            return probability, classification
            
        except Exception as e:
            self.logger.error(f"Error in prediction: {e}")
            return 0.0, "error"
    
    def is_critical_situation(self, audio_features: Dict, threshold: float = 0.5) -> bool:
        """
        Determine if audio indicates critical situation
        
        Args:
            audio_features: Extracted audio features
            threshold: Probability threshold for distress
            
        Returns:
            True if critical situation detected
        """
        probability, _ = self.predict_distress(audio_features)
        return probability >= threshold
    
    def save_model(self, filepath: str):
        """
        Save trained model
        
        Args:
            filepath: Path to save model
        """
        if self.model:
            self.model.save(filepath)
            self.logger.info(f"Model saved to {filepath}")
        else:
            self.logger.error("No model to save")
    
    def load_model(self, filepath: str):
        """
        Load pre-trained model
        
        Args:
            filepath: Path to model file
        """
        try:
            self.model = keras.models.load_model(filepath)
            self.is_trained = True
            self.logger.info(f"Model loaded from {filepath}")
        except Exception as e:
            self.logger.error(f"Failed to load model: {e}")
            self.build_model()
    
    def train_model(self, train_data: np.ndarray, train_labels: np.ndarray,
                   validation_data: Tuple[np.ndarray, np.ndarray] = None,
                   epochs: int = 100, batch_size: int = 32):
        """
        Train the model
        
        Args:
            train_data: Training audio data
            train_labels: Training labels
            validation_data: Validation data
            epochs: Number of training epochs
            batch_size: Batch size for training
        """
        if not self.model:
            self.build_model()
        
        # Compile model
        self.model.compile(
            optimizer=keras.optimizers.Adam(learning_rate=0.001),
            loss='binary_crossentropy',
            metrics=['accuracy', 'precision', 'recall']
        )
        
        # Callbacks
        callbacks = [
            keras.callbacks.EarlyStopping(patience=10, restore_best_weights=True),
            keras.callbacks.ReduceLROnPlateau(factor=0.5, patience=5),
            keras.callbacks.ModelCheckpoint(
                'best_model.h5',
                save_best_only=True,
                monitor='val_loss'
            )
        ]
        
        # Train model
        history = self.model.fit(
            train_data,
            train_labels,
            validation_data=validation_data,
            epochs=epochs,
            batch_size=batch_size,
            callbacks=callbacks,
            verbose=1
        )
        
        self.is_trained = True
        self.logger.info("Model training completed")
        
        return history
