# ML Model Documentation

## Directory Structure

### `data/`
Contains training datasets and processed features. The `datasets/` subfolder includes UrbanSound8K and ESC-50 audio datasets with raw audio files and metadata CSVs. The `processed/` subfolder contains `combined_dataset.npz` (2.3 GB) - the preprocessed training data ready for model training.

### `saved_models/`
Stores trained model files and evaluation results. Contains `best_model.h5` (9.9 MB, current production model), `final_model.h5`, `model.tflite` (mobile version), and performance visualizations (confusion matrices, ROC curves, PR curves). TensorBoard logs are stored in `logs/` subfolder, and `metrics.json` contains numerical performance data.

---

## Files

### `train_combined_model.py` ✅ USED
Main training script that built the current production model. Loads `combined_dataset.npz`, trains CNN-LSTM architecture, and saves `best_model.h5` with callbacks for model checkpointing, early stopping, and learning rate scheduling. Created the production model on Oct 12, 2025 at 22:59.

### `distress_detector.py` ✅ USED
Defines the CNN-LSTM hybrid neural network architecture with 855,617 parameters. Contains model building logic using convolutional layers for feature extraction and bidirectional LSTM layers for temporal pattern recognition. Used by `train_combined_model.py` to create the model structure.

### `model_evaluator.py` ✅ USED
Provides comprehensive model evaluation and visualization tools. Generates confusion matrices, ROC curves, precision-recall curves, classification reports, and various performance metrics. Used by training scripts to assess model performance and create evaluation plots.

### `audio_processor.py`
Real-time audio processing utilities for inference and monitoring. Handles audio loading, resampling, normalization, mel spectrogram generation, and feature extraction for live audio streams. Used by `realtime_monitor.py` for runtime inference, not during model training.

### `realtime_monitor.py`
Real-time audio monitoring system for production deployment. Continuously monitors audio input streams, runs inference using `best_model.h5`, and triggers alerts when distress signals are detected above threshold. Integrates with backend services for emergency response.

### `test_best_model.py`
Validation script to test the trained model on held-out test data. Loads `best_model.h5` and evaluates performance on `combined_dataset.npz` test split, generating classification reports, accuracy metrics, and sample predictions.

### `rigorous_model_test.py`
Comprehensive testing suite that performs extensive model evaluation on 1,585 test samples. Generates confusion matrix, ROC curve, precision-recall curve, score distribution plots, and detailed performance metrics. Results saved as PNG images and `rigorous_test_results.json`.

### `test_mic.py`
Interactive testing tool for real-time microphone input testing. Records 3-second audio clips from microphone, processes them through the trained model, and displays distress detection predictions with confidence scores. Useful for demos and manual validation.

### `run_training.py`
Simplified training wrapper script that provides a command-line interface. Calls training pipeline with default configurations and dataset paths. Alternative entry point for starting model training.

---

## Generated Files

### `training.log`
Training process log file. Contains training progress, epoch metrics, loss values, and debugging information generated during model training sessions.

### `rigorous_test_output.txt`
Text output from comprehensive model testing. Contains detailed test results, classification metrics, confusion matrix, ROC AUC scores, and performance statistics from `rigorous_model_test.py`.

---

## Model Files in `saved_models/`

### `best_model.h5`
Current production model (9.9 MB, Oct 12 22:59). Keras H5 format with 95.99% ROC AUC, 88.59% recall, and 70.78% precision. Used by backend API (`backend/ml_service.py`) for audio distress detection.

### `final_model.h5`
Earlier model version (9.9 MB, Sep 27). Previous training attempt before the current best model was created.

### `model.tflite`
TensorFlow Lite model (958 KB) for mobile deployment. Optimized version for running on Flutter mobile app with reduced size and faster inference on mobile devices.

### `metrics.json`
JSON file containing numerical performance metrics from training and testing. Includes accuracy, loss, precision, recall, F1-score, and other evaluation metrics.

### `rigorous_test_results.json`
Detailed test results from comprehensive evaluation. Contains confusion matrix, ROC AUC, precision-recall metrics, threshold analysis, and per-class performance statistics.

### Performance Visualizations
- `training_history.png` - Training and validation loss/accuracy curves over epochs
- `rigorous_test_confusion_matrix.png` - Visual confusion matrix showing true/false positives/negatives
- `rigorous_test_roc_curve.png` - ROC curve with AUC score
- `rigorous_test_pr_curve.png` - Precision-recall curve
- `rigorous_test_distribution.png` - Prediction score distributions for normal vs distress classes

---

## Training Pipeline Used

**Files Used to Build Production Model:**
1. `train_combined_model.py` - Main training script
2. `distress_detector.py` - Model architecture
3. `model_evaluator.py` - Performance evaluation
4. `data/processed/combined_dataset.npz` - Preprocessed dataset (2.3 GB)

**Result:** `saved_models/best_model.h5` with 95.99% ROC AUC, 88.59% recall

