import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class StatusIndicator extends StatelessWidget {
  final bool isMonitoring;
  final bool isEmergency;
  final String? customMessage;

  const StatusIndicator({
    super.key,
    required this.isMonitoring,
    required this.isEmergency,
    this.customMessage,
  });

  @override
  Widget build(BuildContext context) {
    String message;
    Color statusColor;
    IconData statusIcon;

    if (isEmergency) {
      message = customMessage ?? 'EMERGENCY DETECTED - HELP ON THE WAY';
      statusColor = AppTheme.emergencyColor;
      statusIcon = Icons.warning;
    } else if (isMonitoring) {
      message = 'Listening for emergency sounds...';
      statusColor = AppTheme.primaryColor;
      statusIcon = Icons.hearing;
    } else {
      message = 'Monitoring stopped';
      statusColor = AppTheme.textSecondary;
      statusIcon = Icons.pause_circle_filled;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(AppTheme.spacingMD),
      decoration: BoxDecoration(
        gradient: isEmergency 
            ? AppTheme.emergencyGradient
            : LinearGradient(
                colors: [
                  statusColor.withOpacity(0.1),
                  statusColor.withOpacity(0.05),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(
          color: statusColor.withOpacity(0.3),
          width: 1,
        ),
        boxShadow: isEmergency ? [
          BoxShadow(
            color: statusColor.withOpacity(0.2),
            blurRadius: 10,
            spreadRadius: 2,
          ),
        ] : null,
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                statusIcon,
                color: statusColor,
                size: 24,
              ),
              const SizedBox(width: AppTheme.spacingSM),
              Expanded(
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 16,
                    fontWeight: isEmergency ? FontWeight.bold : FontWeight.w500,
                    letterSpacing: isEmergency ? 1.0 : 0.5,
                  ),
                ),
              ),
            ],
          ),
          if (isEmergency) ...[
            const SizedBox(height: AppTheme.spacingSM),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.notifications_active,
                  color: Colors.white,
                  size: 16,
                ),
                const SizedBox(width: AppTheme.spacingXS),
                Text(
                  'Emergency services have been notified',
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.9),
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ],
          if (isMonitoring && !isEmergency) ...[
            const SizedBox(height: AppTheme.spacingSM),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                StatusLight(
                  isActive: true,
                  isEmergency: false,
                  isCritical: false,
                ),
                const SizedBox(width: AppTheme.spacingSM),
                Text(
                  'Active monitoring',
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class StatusLight extends StatefulWidget {
  final bool isActive;
  final bool isEmergency;
  final bool isCritical;
  
  const StatusLight({
    super.key,
    required this.isActive,
    required this.isEmergency,
    this.isCritical = false,
  });

  @override
  State<StatusLight> createState() => _StatusLightState();
}

class _StatusLightState extends State<StatusLight>
    with TickerProviderStateMixin {
  late AnimationController _colorController;
  late Animation<Color?> _colorAnimation;

  @override
  void initState() {
    super.initState();
    _colorController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    );
    
    _colorAnimation = ColorTween(
      begin: AppTheme.textSecondary,
      end: AppTheme.primaryColor,
    ).animate(CurvedAnimation(
      parent: _colorController,
      curve: Curves.easeInOut,
    ));
  }

  @override
  void didUpdateWidget(StatusLight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _colorController.repeat(reverse: true);
    } else if (!widget.isActive && oldWidget.isActive) {
      _colorController.stop();
      _colorController.reverse();
    }
  }

  @override
  void dispose() {
    _colorController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Color lightColor;
    
    if (widget.isEmergency || widget.isCritical) {
      lightColor = AppTheme.emergencyColor;
    } else if (widget.isActive) {
      lightColor = _colorAnimation.value ?? AppTheme.primaryColor;
    } else {
      lightColor = AppTheme.textSecondary;
    }

    return Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        color: lightColor,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: lightColor.withOpacity(0.7),
            blurRadius: 8,
            spreadRadius: 2,
          ),
        ],
      ),
    );
  }
}

class ConnectionStatusIndicator extends StatelessWidget {
  final bool isConnected;
  final String? serverName;

  const ConnectionStatusIndicator({
    super.key,
    required this.isConnected,
    this.serverName,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: isConnected ? Colors.green : Colors.red,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: AppTheme.spacingSM),
        Text(
          isConnected 
              ? (serverName != null ? 'Connected to $serverName' : 'Connected')
              : 'Disconnected',
          style: TextStyle(
            color: isConnected ? Colors.green : Colors.red,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
