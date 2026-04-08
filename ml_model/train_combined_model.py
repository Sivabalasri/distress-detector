#!/usr/bin/env python3
"""
Train Distress Detection Model on Combined Real Dataset
Uses UrbanSound8K + ESC-50 combined dataset
"""

import numpy as np
import tensorflow as tf
from pathlib import Path
import logging
from datetime import datetime
import json
from distress_detector import DistressDetector
from model_evaluator import ModelEvaluator
import matplotlib.pyplot as plt
from sklearn.metrics import classification_report, confusion_matrix
import seaborn as sns

logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(levelname)s - %(message)s'
)
logger = logging.getLogger(__name__)


class CombinedModelTrainer:
    """Train distress detection model on combined dataset"""
    
    def __init__(self, output_dir: str = "saved_models"):
        self.output_dir = Path(output_dir)
        self.output_dir.mkdir(parents=True, exist_ok=True)
        
        self.model = None
        self.history = None
        
    def load_combined_dataset(self, data_path: str):
        """Load the prepared combined dataset"""
        logger.info("=" * 80)
        logger.info("Loading Combined Dataset")
        logger.info("=" * 80)
        
        data = np.load(data_path)
        
        X_train = data['X_train']
        X_val = data['X_val']
        X_test = data['X_test']
        y_train = data['y_train']
        y_val = data['y_val']
        y_test = data['y_test']
        
        logger.info(f"Training set: {X_train.shape}")
        logger.info(f"Validation set: {X_val.shape}")
        logger.info(f"Test set: {X_test.shape}")
        logger.info(f"Distress ratio in training: {np.sum(y_train) / len(y_train) * 100:.2f}%")
        
        return X_train, X_val, X_test, y_train, y_val, y_test
    
    def create_model(self, input_shape):
        """Create and compile the model"""
        logger.info("=" * 80)
        logger.info("Creating Model Architecture")
        logger.info("=" * 80)
        
        sequence_length = input_shape[0]  # Get sequence length from input shape
        detector = DistressDetector(sequence_length=sequence_length)
        detector.build_advanced_model()
        
        logger.info("Model created successfully")
        logger.info(f"Total parameters: {detector.model.count_params():,}")
        
        return detector.model
    
    def train_model(self, X_train, y_train, X_val, y_val, epochs=50, batch_size=32):
        """Train the model"""
        logger.info("=" * 80)
        logger.info("Starting Model Training")
        logger.info("=" * 80)
        
        # Calculate class weights for imbalanced dataset
        neg_samples = np.sum(y_train == 0)
        pos_samples = np.sum(y_train == 1)
        total = len(y_train)
        
        weight_for_0 = (1 / neg_samples) * (total / 2.0)
        weight_for_1 = (1 / pos_samples) * (total / 2.0)
        
        class_weights = {0: weight_for_0, 1: weight_for_1}
        
        logger.info(f"Class weights: {class_weights}")
        logger.info(f"Epochs: {epochs}, Batch size: {batch_size}")
        
        # Callbacks
        callbacks = [
            tf.keras.callbacks.ModelCheckpoint(
                filepath=str(self.output_dir / 'best_model.h5'),
                monitor='val_loss',
                save_best_only=True,
                verbose=1
            ),
            tf.keras.callbacks.EarlyStopping(
                monitor='val_loss',
                patience=10,
                restore_best_weights=True,
                verbose=1
            ),
            tf.keras.callbacks.ReduceLROnPlateau(
                monitor='val_loss',
                factor=0.5,
                patience=5,
                min_lr=1e-7,
                verbose=1
            ),
            tf.keras.callbacks.TensorBoard(
                log_dir=str(self.output_dir / 'logs' / datetime.now().strftime('%Y%m%d-%H%M%S')),
                histogram_freq=1
            )
        ]
        
        # Train model
        history = self.model.fit(
            X_train, y_train,
            validation_data=(X_val, y_val),
            epochs=epochs,
            batch_size=batch_size,
            class_weight=class_weights,
            callbacks=callbacks,
            verbose=1
        )
        
        self.history = history
        
        logger.info("Training completed")
        
        return history
    
    def evaluate_model(self, X_test, y_test):
        """Evaluate model on test set"""
        logger.info("=" * 80)
        logger.info("Evaluating Model on Test Set")
        logger.info("=" * 80)
        
        # Predictions
        y_pred_prob = self.model.predict(X_test)
        y_pred = (y_pred_prob > 0.5).astype(int).flatten()
        
        # Metrics
        test_loss, test_accuracy = self.model.evaluate(X_test, y_test, verbose=0)
        
        logger.info(f"Test Loss: {test_loss:.4f}")
        logger.info(f"Test Accuracy: {test_accuracy:.4f}")
        
        # Classification report
        logger.info("\nClassification Report:")
        logger.info("\n" + classification_report(y_test, y_pred, 
                                                 target_names=['Normal', 'Distress']))
        
        # Confusion matrix
        cm = confusion_matrix(y_test, y_pred)
        logger.info("\nConfusion Matrix:")
        logger.info(f"\n{cm}")
        
        return {
            'test_loss': float(test_loss),
            'test_accuracy': float(test_accuracy),
            'predictions': y_pred,
            'confusion_matrix': cm.tolist()
        }
    
    def plot_training_history(self):
        """Plot training history"""
        if self.history is None:
            logger.warning("No training history to plot")
            return
        
        fig, axes = plt.subplots(1, 2, figsize=(15, 5))
        
        # Loss
        axes[0].plot(self.history.history['loss'], label='Training Loss')
        axes[0].plot(self.history.history['val_loss'], label='Validation Loss')
        axes[0].set_title('Model Loss')
        axes[0].set_xlabel('Epoch')
        axes[0].set_ylabel('Loss')
        axes[0].legend()
        axes[0].grid(True)
        
        # Accuracy
        axes[1].plot(self.history.history['accuracy'], label='Training Accuracy')
        axes[1].plot(self.history.history['val_accuracy'], label='Validation Accuracy')
        axes[1].set_title('Model Accuracy')
        axes[1].set_xlabel('Epoch')
        axes[1].set_ylabel('Accuracy')
        axes[1].legend()
        axes[1].grid(True)
        
        plt.tight_layout()
        plt.savefig(self.output_dir / 'training_history.png', dpi=300, bbox_inches='tight')
        logger.info(f"Training history plot saved to {self.output_dir / 'training_history.png'}")
        plt.close()
    
    def save_model(self, model_name='final_model.h5'):
        """Save the trained model"""
        model_path = self.output_dir / model_name
        self.model.save(str(model_path))
        logger.info(f"Model saved to {model_path}")
        
        # Save model summary
        with open(self.output_dir / 'model_summary.txt', 'w') as f:
            self.model.summary(print_fn=lambda x: f.write(x + '\n'))
        logger.info(f"Model summary saved to {self.output_dir / 'model_summary.txt'}")
    
    def optimize_for_mobile(self):
        """Convert model to TensorFlow Lite for mobile deployment"""
        logger.info("=" * 80)
        logger.info("Optimizing Model for Mobile Deployment")
        logger.info("=" * 80)
        
        try:
            converter = tf.lite.TFLiteConverter.from_keras_model(self.model)
            
            # Optimization settings
            converter.optimizations = [tf.lite.Optimize.DEFAULT]
            converter.target_spec.supported_ops = [
                tf.lite.OpsSet.TFLITE_BUILTINS,
                tf.lite.OpsSet.SELECT_TF_OPS
            ]
            converter._experimental_lower_tensor_list_ops = False
            
            # Convert
            tflite_model = converter.convert()
            
            # Save
            tflite_path = self.output_dir / 'model.tflite'
            with open(tflite_path, 'wb') as f:
                f.write(tflite_model)
            
            logger.info(f"TFLite model saved to {tflite_path}")
            logger.info(f"TFLite model size: {len(tflite_model) / 1024 / 1024:.2f} MB")
            
            return True
            
        except Exception as e:
            logger.error(f"TFLite conversion failed: {e}")
            logger.info("Saving Keras model without TFLite optimization")
            return False
    
    def run_complete_pipeline(self, data_path: str, epochs=50, batch_size=32):
        """Run the complete training pipeline"""
        logger.info("=" * 80)
        logger.info("DISTRESS DETECTION MODEL TRAINING PIPELINE")
        logger.info("=" * 80)
        
        # Load data
        X_train, X_val, X_test, y_train, y_val, y_test = self.load_combined_dataset(data_path)
        
        # Create model
        input_shape = X_train.shape[1:]
        self.model = self.create_model(input_shape)
        
        # Train model
        history = self.train_model(X_train, y_train, X_val, y_val, 
                                   epochs=epochs, batch_size=batch_size)
        
        # Evaluate model
        results = self.evaluate_model(X_test, y_test)
        
        # Plot history
        self.plot_training_history()
        
        # Save model
        self.save_model()
        
        # Optimize for mobile
        self.optimize_for_mobile()
        
        # Save metrics
        metrics = {
            'test_loss': results['test_loss'],
            'test_accuracy': results['test_accuracy'],
            'confusion_matrix': results['confusion_matrix'],
            'training_epochs': len(history.history['loss']),
            'final_train_accuracy': float(history.history['accuracy'][-1]),
            'final_val_accuracy': float(history.history['val_accuracy'][-1])
        }
        
        with open(self.output_dir / 'metrics.json', 'w') as f:
            json.dump(metrics, f, indent=4)
        
        logger.info("=" * 80)
        logger.info("Training Pipeline Completed Successfully")
        logger.info("=" * 80)
        logger.info(f"Final Test Accuracy: {results['test_accuracy']:.4f}")
        logger.info(f"Model saved to: {self.output_dir}")
        logger.info("=" * 80)
        
        return results


def main():
    """Main training function"""
    
    # Initialize trainer
    trainer = CombinedModelTrainer(output_dir="saved_models")
    
    # Path to prepared dataset
    data_path = "data/processed/combined_dataset.npz"
    
    # Check if data exists
    if not Path(data_path).exists():
        logger.error(f"Dataset not found at {data_path}")
        logger.error("Please run prepare_combined_dataset.py first")
        return
    
    # Run complete pipeline
    results = trainer.run_complete_pipeline(
        data_path=data_path,
        epochs=50,
        batch_size=32
    )
    
    return results


if __name__ == "__main__":
    main()

