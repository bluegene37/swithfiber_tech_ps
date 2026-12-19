// Gene - Dec, 19, 2026: prominent in-app location disclosure shown before Android/iOS GPS prompts
import 'package:flutter/material.dart';

import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';

class GpsDisclosureDialog extends StatelessWidget {
  const GpsDisclosureDialog({super.key});

  static Future<bool> show(BuildContext context) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const GpsDisclosureDialog(),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final secondary = AppTheme.secondaryInkOf(context);

    return AlertDialog(
      key: const ValueKey('gps_disclosure_dialog'),
      backgroundColor: isDark ? AppTheme.darkCard : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.location_on_rounded,
            size: 24,
            color: AppTheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'On-Duty Location Access',
              style: context.text.titleMedium,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Gene - Dec, 19, 2026: match Play background location disclosure wording for closed-app tracking
              /*
              Text(
                'SF Tech collects precise GPS location data to calculate '
                'distances to jobs, stamp installation photos, and share your '
                'live location with Switch Fiber Dispatch while you are on duty.',
                style: context.text.bodyMedium,
              ),
              const SizedBox(height: 12),
              _BulletRow(
                icon: Icons.directions_car_rounded,
                text:
                    'Runs while traveling between sites, including when your screen is locked or Google Maps/Waze is open.',
                color: secondary,
              ),
              */
              Text(
                'SF Tech collects location data to enable live dispatch '
                'tracking, calculate job distances, and geotag completion '
                'photos while you are on duty, even when the app is closed '
                'or not in use.',
                style: context.text.bodyMedium,
              ),
              const SizedBox(height: 12),
              _BulletRow(
                icon: Icons.directions_car_rounded,
                text:
                    'Keeps tracking your route while traveling between sites, including when the screen is locked, you switch to Google Maps/Waze, or the app is closed.',
                color: secondary,
              ),
              const SizedBox(height: 8),
              _BulletRow(
                icon: Icons.notifications_active_outlined,
                text:
                    'Shows an ongoing status-bar notification whenever live tracking is active.',
                color: secondary,
              ),
              const SizedBox(height: 8),
              _BulletRow(
                icon: Icons.toggle_off_outlined,
                text:
                    'You can pause tracking anytime under Me > Field GPS Tracking (unless a work clock is running).',
                color: secondary,
              ),
              const SizedBox(height: 12),
              /*
              Text(
                'On the next step, Android will ask for location and notification permissions so this tracking notification stays visible.',
                style: context.text.bodySmall!.copyWith(color: secondary),
              ),
              */
              Text(
                'Next, Android will ask for location access (select "Allow all the time" for background tracking) and notification permission so the active tracking notification stays visible.',
                style: context.text.bodySmall!.copyWith(color: secondary),
              ),
            ],
          ),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      actions: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.end,
          children: [
            TextButton(
              key: const ValueKey('gps_disclosure_not_now_button'),
              style: TextButton.styleFrom(
                minimumSize: const Size(88, AppTheme.minTarget),
              ),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Not Now'),
            ),
            FilledButton(
              key: const ValueKey('gps_disclosure_continue_button'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(112, AppTheme.minTarget),
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Continue'),
            ),
          ],
        ),
      ],
    );
  }
}

class _BulletRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color color;

  const _BulletRow({
    required this.icon,
    required this.text,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: context.text.bodySmall,
          ),
        ),
      ],
    );
  }
}
