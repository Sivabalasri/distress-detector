"""
Model Evaluation Script for Distress Detection
Handles comprehensive model performance analysis and visualization
"""

import numpy as np
import matplotlib.pyplot as plt
import seaborn as sns
import pandas as pd
from tensorflow import keras
from sklearn.metrics import (
    accuracy_score, precision_score, recall_score, f1_score,
    classification_report, confusion_matrix, roc_curve, auc
)
import os
from pathlib import Path
import logging
from typing import Dict, List, Tuple, Any
import json
from datetime import datetime

class ModelEvaluator:
    """
    Comprehensive model evaluation for distress detection
    """
    
    def __init__(self, model_path: str, output_dir: str = "evaluation_results"):
        """
        Initialize model evaluator
        
        Args:
            model_path: Path to trained model
            output_dir: Directory to save evaluation results
        """
        self.model_path = Path(model_path)
        self.output_dir = Path(output_dir)
        self.output_dir.mkdir(exist_ok=True)
        
        # Setup logging
        logging.basicConfig(level=logging.INFO)
        self.logger = logging.getLogger(__name__)
        
        # Load model
        try:
            self.model = keras.models.load_model(self.model_path)
            self.logger.info(f"Model loaded from {self.model_path}")
        except Exception as e:
            self.logger.error(f"Failed to load model: {e}")
            raise
        
        # Store results
        self.evaluation_results = {}
    
    def evaluate_performance(self, X_test: np.ndarray, y_test: np.ndarray,
                           class_names: List[str] = ['Normal', 'Distress']) -> Dict[str, Any]:
        """
        Evaluate model performance on test set
        
        Args:
            X_test: Test features
            y_test: Test labels
            class_names: Class labels for reporting
            
        Returns:
            Evaluation metrics dictionary
        """
        self.logger.info("Starting model evaluation...")
        
        # Get predictions
        y_pred_proba = self.model.predict(X_test, verbose=0)
        y_pred = (y_pred_proba > 0.5).astype(int).flatten()
        
        # Calculate metrics
        accuracy = accuracy_score(y_test, y_pred)
        precision = precision_score(y_test, y_pred, zero_division=0)
        recall = recall_score(y_test, y_pred, zero_division=0)
        f1 = f1_score(y_test, y_pred, zero_division=0)
        
        # ROC metrics
        fpr, tpr, thresholds = roc_curve(y_test, y_pred_proba)
        roc_auc = auc(fpr, tpr)
        
        metrics = {
            'accuracy': float(accuracy),
            'precision': float(precision),
            'recall': float(recall),
            'f1_score': float(f1),
            'roc_auc': float(roc_auc),
            'thresholds': thresholds.tolist(),
            'fpr': fpr.tolist(),
            'tpr': tpr.tolist()
        }
        
        # Detailed classification report
        class_report = classification_report(
            y_test, y_pred, target_names=class_names, output_dict=True
        )
        metrics['classification_report'] = class_report
        
        # Confusion matrix
        confusion_mat = confusion_matrix(y_test, y_pred)
        
        self.evaluation_results = {
            'metrics': metrics,
            'confusion_matrix': confusion_mat.tolist(),
            'true_labels': y_test.tolist(),
            'predicted_labels': y_pred.tolist(),
            'prediction_probabilities': y_pred_proba.flatten().tolist()
        }
        
        self.logger.info(f"Evaluation complete: Accuracy={accuracy:.3f}, F1={f1:.3f}")
        
        return self.evaluation_results
    
    def plot_confusion_matrix(self, y_true: np.ndarray, y_pred: np.ndarray,
                            class_names: List[str] = ['Normal', 'Distress'],
                            save_path: str = None) -> plt.Figure:
        """
        Plot confusion matrix
        
        Args:
            y_true: True labels
            y_pred: Predicted labels
            class_names: Class labels
            save_path: Path to save figure
            
        Returns:
            Matplotlib figure
        """
        cm = confusion_matrix(y_true, y_pred)
        
        plt.figure(figsize=(8, 6))
        sns.heatmap(cm, annot=True, fmt='d', cmap='Blues',
                   xticklabels=class_names, yticklabels=class_names)
        plt.title('Confusion Matrix')
        plt.ylabel('True Label')
        plt.xlabel('Predicted Label')
        
        if save_path:
            plt.savefig(save_path, dpi=300, bbox_inches='tight')
        
        return plt.gcf()
    
    def plot_roc_curve(self, y_true: np.ndarray, y_pred_proba: np.ndarray,
                      save_path: str = None) -> plt.Figure:
        """
        Plot ROC curve
        
        Args:
            y_true: True labels
            y_pred_proba: Predicted probabilities
            save_path: Path to save figure
            
        Returns:
            Matplotlib figure
        """
        fpr, tpr, _ = roc_curve(y_true, y_pred_proba)
        auc_score = auc(fpr, tpr)
        
        plt.figure(figsize=(8, 6))
        plt.plot(fpr, tpr, color='darkorange', lw=2, 
                label=f'ROC curve (AUC = {auc_score:.3f})')
        plt.plot([0, 1], [0, 1], color='navy', lw=2, linestyle='--')
        plt.xlim([0.0, 1.0])
        plt.ylim([0.0, 1.05])
        plt.xlabel('False Positive Rate')
        plt.ylabel('True Positive Rate')
        plt.title('Receiver Operating Characteristic (ROC) Curve')
        plt.legend(loc="lower right")
        
        if save_path:
            plt.savefig(save_path, dpi=300, bbox_inches='tight')
        
        return plt.gcf()
    
    def plot_precision_recall_curve(self, y_true: np.ndarray, y_pred_proba: np.ndarray,
                                   save_path: str = None) -> plt.Figure:
        """
        Plot Precision-Recall curve
        
        Args:
            y_true: True labels
            y_pred_proba: Predicted probabilities
            save_path: Path to save figure
            
        Returns:
            Matplotlib figure
        """
        precision, recall, _ = roc_curve(y_true, y_pred_proba)
        pr_auc = auc(recall, precision)
        
        plt.figure(figsize=(8, 6))
        plt.plot(recall, precision, color='blue', lw=2,
                label=f'PR curve (AUC = {pr_auc:.3f})')
        plt.xlabel('Recall')
        plt.ylabel('Precision')
        plt.title('Precision-Recall Curve')
        plt.legend(loc='lower left')
        
        if save_path:
            plt.savefig(save_path, dpi=300, bbox_inches='tight')
        
        return plt.gcf()
    
    def analyze_error_cases(self, X_test: np.ndarray, y_test: np.ndarray,
                          y_pred: np.ndarray, num_samples: int = 10) -> pd.DataFrame:
        """
        Analyze cases where model made mistakes
        
        Args:
            X_test: Test set features
            y_test: True labels
            y_pred: Predicted labels
            num_samples: Number of error samples to analyze
            
        Returns:
            DataFrame containing error analysis
        """
        # Find errors
        incorrect_indices = np.where(y_test != y_pred)[0]
        num_errors = min(num_samples, len(incorrect_indices))
        
        if num_errors == 0:
            self.logger.info("No prediction errors found!")
            return pd.DataFrame()
        
        selected_indices = np.random.choice(
            incorrect_indices, size=num_errors, replace=False
        )
        
        # Analyze feature characteristics
        error_analysis = []
        
        for idx in selected_indices:
            sample_analysis = {
                'index': idx,
                'true_label': y_test[idx],
                'predicted_label': y_pred[idx],
                'prediction_probability': self.model.predict(
                    X_test[idx:idx+1], verbose=0
                )[0][0]
            }
            
            # Analyze audio features
            sample = X_test[idx]
            
            # Calculate feature statistics
            sample_analysis.update({
                'mfcc_mean': np.mean(sample),
                'mfcc_std': np.std(sample),
                'mfcc_max': np.max(sample),
                'mfcc_min': np.min(sample),
                'feature_energy': np.sum(sample**2),
                'feature_complexity': np.sum(np.diff(sample)**2)
            })
            
            error_analysis.append(sample_analysis)
        
        df = pd.DataFrame(error_analysis)
        self.logger.info(f"Analyzed {len(df)} error cases")
        
        return df
    
    def prediction_confidence_analysis(self, y_true: np.ndarray, y_pred_proba: np.ndarray) -> Dict[str, float]:
        """
        Analyze prediction confidence
        
        Args:
            y_true: True labels
            y_pred_proba: Predicted probabilities
            
        Returns:
            Confidence analysis dictionary
        """
        y_pred_proba = y_pred_proba.flatten()
        correct = y_true == (y_pred_proba > 0.5).astype(int)
        
        # Confidence for correct vs incorrect
        confidence_stats = {
            'avg_confidence_correct': float(np.mean([p if y_true[i] else 1-p 
                                                    for i, p in enumerate(y_pred_proba) 
                                                    if correct[i]])),
            'avg_confidence_incorrect': float(np.mean([p if y_true[i] else 1-p 
                                                      for i, p in enumerate(y_pred_proba) 
                                                      if not correct[i]])),
            'avg_high_confidence': float(np.mean([
                p for p in y_pred_proba if p > 0.8 or p < 0.2
            ])) if any(p > 0.8 or p < 0.2 for p in y_pred_proba) else 0.0,
            'uncertain_predictions': float(np.sum([1 for p in y_pred_proba 
                                                   if 0.3 <= p <= 0.7]) / len(y_pred_proba))
        }
        
        return confidence_stats
    
    def save_detailed_report(self, save_path: str = None):
        """
        Save detailed evaluation report to JSON
        
        Args:
            save_path: Path to save report
        """
        if save_path is None:
            save_path = self.output_dir / f'evaluation_report_{datetime.now().strftime("%Y%m%d_%H%M%S")}.json'
        
        # Serialize numpy arrays
        def convert_for_json(obj):
            if isinstance(obj, np.ndarray):
                return obj.tolist()
            elif isinstance(obj, np.integer):
                return int(obj)
            elif isinstance(obj, np.floating):
                return float(obj)
            raise TypeError
        
        with open(save_path, 'w') as f:
            json.dump(self.evaluation_results, f, default=convert_for_json, indent=2)
        
        self.logger.info(f"Detailed report saved to {save_path}")
    
    def plot_comprehensive_evaluation(self, X_test: np.ndarray, y_test: np.ndarray):
        """
        Generate comprehensive evaluation plots
        
        Args:
            X_test: Test features
            y_test: Test labels
        """
        self.logger.info("Generating comprehensive evaluation plots...")
        
        # Get predictions
        y_pred_proba = self.model.predict(X_test, verbose=0)
        y_pred = (y_pred_proba > 0.5).astype(int).flatten()
        
        # Generate all plots
        fig_paths = []
        
        try:
            # Confusion matrix
            confusion_path = self.output_dir / 'confusion_matrix.png'
            self.plot_confusion_matrix(y_test, y_pred, save_path=str(confusion_path))
            fig_paths.append(str(confusion_path))
            
            # ROC curve
            roc_path = self.output_dir / 'roc_curve.png'
            self.plot_roc_curve(y_test, y_pred_proba, save_path=str(roc_path))
            fig_paths.append(str(roc_path))
            
            # Precision-Recall curve
            pr_path = self.output_dir / 'precision_recall_curve.png'
            self.plot_precision_recall_curve(y_test, y_pred_proba, save_path=str(pr_path))
            fig_paths.append(str(pr_path))
            
            self.logger.info(f"Evaluation plots saved: {fig_paths}")
            
        except Exception as e:
            self.logger.error(f"Error generating plots: {e}")

def evaluate_model_cli():
    """
    Command line interface for model evaluation
    """
    import argparse
    
    parser = argparse.ArgumentParser(description='Evaluate distress detection model')
    parser.add_argument('--model-path', required=True, help='Path to trained model')
    parser.add_argument('--test-data', required=True, help='Path to test data (npz file)')
    parser.add_argument('--output-dir', default='evaluation_results', help='Output directory')
    
    args = parser.parse_args()
    
    try:
        # Load test data
        test_data = np.load(args.test_data)
        X_test = test_data['X_test']
        y_test = test_data['y_test']
        
        # Initialize evaluator
        evaluator = ModelEvaluator(args.model_path, args.output_dir)
        
        # Run evaluation
        results = evaluator.evaluate_performance(X_test, y_test)
        
        # Plot evaluation
        evaluator.plot_comprehensive_evaluation(X_test, y_test)
        
        # Save detailed report
        evaluator.save_detailed_report()
        
        print("Model evaluation complete!")
        for metric, value in results['metrics'].items():
            if isinstance(value, (int, float)):
                print(f"{metric}: {value:.4f}")
        
    except Exception as e:
        print(f"Error in evaluation: {e}")

if __name__ == "__main__":
    evaluate_model_cli()


